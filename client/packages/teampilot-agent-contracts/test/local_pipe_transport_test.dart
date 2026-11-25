import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('local pipe transport forwards launch spec and channel io', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);

    final channel = await transport.open(
      const TransportLaunchSpec(
        executable: 'fake',
        arguments: ['--acp'],
        environment: {'A': 'B'},
        workingDirectory: '/work',
      ),
    );

    expect(starter.request?.executable, 'fake');
    expect(starter.request?.arguments, ['--acp']);
    expect(starter.request?.environment, {'A': 'B'});
    expect(starter.request?.workingDirectory, '/work');

    channel.write(Uint8List.fromList([1]));
    expect(starter.io.written, [
      Uint8List.fromList([1]),
    ]);

    final input = channel.input.first;
    starter.io.stdout.add(Uint8List.fromList([2]));
    expect(await input, [2]);

    starter.io.finish(3);
    expect(await channel.exitCode, 3);
  });

  test('close is idempotent and delegates once', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);
    final channel = await transport.open(_spec);

    await channel.close();
    await channel.close();

    expect(starter.io.closeCalls, 1);
  });
}

const _spec = TransportLaunchSpec(
  executable: 'fake',
  arguments: [],
  environment: {},
  workingDirectory: '/work',
);

final class _FakeProcessStarter implements ProcessStarter {
  late final _FakeProcessIo io;
  TransportLaunchSpec? request;

  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    request = TransportLaunchSpec(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    io = _FakeProcessIo();
    return (
      stdout: io.stdout.stream,
      stderr: io.stderr.stream,
      exitCode: io.exit.future,
      write: io.write,
      close: io.close,
    );
  }
}

final class _FakeProcessIo {
  final stdout = StreamController<Uint8List>.broadcast();
  final stderr = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  final written = <Uint8List>[];
  int closeCalls = 0;

  void write(Uint8List data) => written.add(data);

  void finish(int code) {
    if (!exit.isCompleted) exit.complete(code);
  }

  Future<void> close() async {
    closeCalls++;
    finish(0);
    await stdout.close();
    await stderr.close();
  }
}
