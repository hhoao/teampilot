import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('local pipe transport forwards spawn plan and channel io', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);

    final channel = await transport.open(
      SpawnPlan(
        executable: 'fake',
        arguments: ['--acp'],
        environment: {'A': 'B'},
        workingDirectory: '/work',
        channelRequirements: const ChannelRequirements(
          requiresPty: false,
          supportsInput: true,
          supportsOutput: true,
          supportsError: true,
        ),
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

  test('process-backed channel exposes the spawned pid', () async {
    final starter = _FakeProcessStarter()..pid = 4242;
    final channel = await LocalPipeTransport(starter).open(_spec);

    expect((channel as ProcessBackedByteChannel).pid, 4242);
  });

  test('rejects PTY requirements before starting a process', () async {
    final starter = _FakeProcessStarter();
    final transport = LocalPipeTransport(starter);

    await expectLater(
      transport.open(
        SpawnPlan(
          executable: 'fake',
          arguments: const [],
          environment: const {},
          workingDirectory: '/work',
          channelRequirements: const ChannelRequirements(
            requiresPty: true,
            supportsInput: true,
            supportsOutput: true,
            supportsError: true,
          ),
        ),
      ),
      throwsStateError,
    );
    expect(starter.request, isNull);
  });

  test(
    'stdin half-close is idempotent and keeps process output open',
    () async {
      final starter = _FakeProcessStarter();
      final channel = await LocalPipeTransport(starter).open(_spec);

      await channel.closeInput();
      await channel.closeInput();

      expect(starter.io.closeInputCalls, 1);
      expect(starter.io.closeCalls, 0);
      expect(starter.io.exit.isCompleted, isFalse);

      final input = channel.input.first;
      starter.io.stdout.add(Uint8List.fromList([2]));
      expect(await input, [2]);

      await channel.close();
    },
  );

  test('concurrent stdin half-close calls share pending work', () async {
    final starter = _FakeProcessStarter();
    final channel = await LocalPipeTransport(starter).open(_spec);
    starter.io.closeInputGate = Completer<void>();

    final first = channel.closeInput();
    final second = channel.closeInput();
    expect(identical(first, second), isTrue);
    expect(starter.io.closeInputCalls, 1);

    starter.io.closeInputGate!.complete();
    await Future.wait([first, second]);
    await channel.close();
  });

  test('failed stdin half-close can be retried', () async {
    final starter = _FakeProcessStarter();
    final channel = await LocalPipeTransport(starter).open(_spec);
    starter.io.closeInputError = StateError('half-close');

    await expectLater(channel.closeInput(), throwsStateError);
    starter.io.closeInputError = null;
    await channel.closeInput();

    expect(starter.io.closeInputCalls, 2);
    expect(starter.io.closeCalls, 0);
    expect(starter.io.exit.isCompleted, isFalse);
    await channel.close();
  });

  test('synchronously failed stdin half-close can be retried', () async {
    final starter = _FakeProcessStarter();
    final channel = await LocalPipeTransport(starter).open(_spec);
    starter.io.closeInputError = StateError('half-close');
    starter.io.throwCloseInputSynchronously = true;

    await expectLater(channel.closeInput(), throwsStateError);
    starter.io.throwCloseInputSynchronously = false;
    starter.io.closeInputError = null;
    await channel.closeInput();

    expect(starter.io.closeInputCalls, 2);
    expect(starter.io.closeCalls, 0);
    expect(starter.io.exit.isCompleted, isFalse);
    await channel.close();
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

final _spec = SpawnPlan(
  executable: 'fake',
  arguments: [],
  environment: {},
  workingDirectory: '/work',
  channelRequirements: const ChannelRequirements(
    requiresPty: false,
    supportsInput: true,
    supportsOutput: true,
    supportsError: true,
  ),
);

final class _FakeProcessStarter implements ProcessStarter {
  late final _FakeProcessIo io;
  SpawnPlan? request;
  int? pid;

  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    request = SpawnPlan(
      executable: executable,
      arguments: arguments,
      environment: environment,
      workingDirectory: workingDirectory,
      channelRequirements: const ChannelRequirements(
        requiresPty: false,
        supportsInput: true,
        supportsOutput: true,
        supportsError: true,
      ),
    );
    io = _FakeProcessIo();
    return (
      stdout: io.stdout.stream,
      stderr: io.stderr.stream,
      exitCode: io.exit.future,
      write: io.write,
      closeInput: io.closeInput,
      close: io.close,
      pid: pid,
    );
  }
}

final class _FakeProcessIo {
  final stdout = StreamController<Uint8List>.broadcast();
  final stderr = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  final written = <Uint8List>[];
  int closeCalls = 0;
  int closeInputCalls = 0;
  Object? closeInputError;
  bool throwCloseInputSynchronously = false;
  Completer<void>? closeInputGate;

  void write(Uint8List data) => written.add(data);

  Future<void> closeInput() {
    closeInputCalls++;
    final gate = closeInputGate;
    return gate == null
        ? _closeInputResult()
        : gate.future.then((_) => _closeInputResult());
  }

  Future<void> _closeInputResult() {
    final error = closeInputError;
    if (error == null) return Future<void>.value();
    if (throwCloseInputSynchronously) throw error;
    return Future<void>.error(error);
  }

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
