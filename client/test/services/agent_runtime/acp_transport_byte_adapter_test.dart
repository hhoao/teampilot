import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/acp/acp_transport_wiring.dart';
import 'package:teampilot/services/agent_runtime/acp_transport_byte_adapter.dart';
import 'package:teampilot/services/acp/acp_transport.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

void main() {
  test('SSH ACP byte transport preserves spawn argv and streams', () async {
    late List<String> recordedArgv;
    late Map<String, String> recordedEnv;
    late String recordedWorkingDirectory;
    final transport = _Transport();
    final exit = Completer<int>();
    final byteTransport = AcpTransportByteTransport(({
      required argv,
      required env,
      required workingDirectory,
      onStderr,
    }) async {
      recordedArgv = argv;
      recordedEnv = env;
      recordedWorkingDirectory = workingDirectory;
      return (transport: transport, processExitCode: exit.future, pid: null);
    });

    final channel = await byteTransport.open(
      SpawnPlan(
        executable: '/remote/bin/claude',
        arguments: ['--acp'],
        environment: {'CLAUDE_CONFIG_DIR': '/remote/cfg'},
        workingDirectory: '/remote/work',
        channelRequirements: ChannelRequirements(
          requiresPty: false,
          supportsInput: true,
          supportsOutput: true,
          supportsError: true,
        ),
      ),
    );

    expect(recordedArgv, ['/remote/bin/claude', '--acp']);
    expect(recordedEnv, {'CLAUDE_CONFIG_DIR': '/remote/cfg'});
    expect(recordedWorkingDirectory, '/remote/work');

    transport.inputController.add(Uint8List.fromList(utf8.encode('in\n')));
    expect(utf8.decode(await channel.input.first), 'in\n');

    channel.write(Uint8List.fromList(utf8.encode('out\n')));
    expect(transport.written, ['out\n']);

    transport.stderrController.add([1, 2, 3]);
    expect(await channel.stderr.first, [1, 2, 3]);

    exit.complete(7);
    expect(await channel.exitCode, 7);
    await channel.close();
    expect(transport.closed, isTrue);
  });

  test(
    'closing without a process exit completes with a synthetic code',
    () async {
      final transport = _Transport();
      final channel =
          await AcpTransportByteTransport(
            ({
              required argv,
              required env,
              required workingDirectory,
              onStderr,
            }) async =>
                (transport: transport, processExitCode: null, pid: null),
          ).open(
            SpawnPlan(
              executable: 'claude-agent-acp',
              arguments: [],
              environment: {},
              workingDirectory: '/remote',
              channelRequirements: ChannelRequirements(
                requiresPty: false,
                supportsInput: true,
                supportsOutput: true,
                supportsError: true,
              ),
            ),
          );

      await channel.close();
      expect(await channel.exitCode, -1);
    },
  );
}

final class _Transport implements AcpTransport {
  final inputController = StreamController<Uint8List>();
  final stderrController = StreamController<List<int>>();
  final written = <String>[];
  bool closed = false;

  @override
  Stream<Uint8List> get input => inputController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  bool get isClosed => closed;

  @override
  void write(String frame) => written.add(frame);

  @override
  Future<void> close() async {
    closed = true;
  }
}
