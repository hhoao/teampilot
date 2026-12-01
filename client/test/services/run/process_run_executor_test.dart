import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/host/process_run_handle.dart';
import 'package:teampilot/services/run/process_run_executor.dart';
import 'package:teampilot/services/run/run_target_resolver.dart';

class FakeProcessHandle implements ProcessRunHandle {
  FakeProcessHandle({
    required this.exitCode,
    Stream<List<int>>? stdout,
    Stream<List<int>>? stderr,
    this.onKill,
  }) : stdout = stdout ?? const Stream.empty(),
       stderr = stderr ?? const Stream.empty();

  @override
  final Future<int> exitCode;

  @override
  final Stream<List<int>> stdout;

  @override
  final Stream<List<int>> stderr;

  final void Function()? onKill;

  @override
  void kill() => onKill?.call();
}

class FakeSpawner {
  String? lastExecutable;
  List<String>? lastArguments;
  String? lastWorkingDirectory;
  Map<String, String>? lastEnvironment;
  bool? lastRunInShell;

  int exitCode = 0;
  Stream<List<int>>? stdout;
  Stream<List<int>>? stderr;
  var killCount = 0;

  Future<ProcessRunHandle> call({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    Map<String, String>? environment,
    bool runInShell = false,
    bool includeParentEnvironment = true,
  }) async {
    lastExecutable = executable;
    lastArguments = arguments;
    lastWorkingDirectory = workingDirectory;
    lastEnvironment = environment;
    lastRunInShell = runInShell;
    return FakeProcessHandle(
      exitCode: Future.value(exitCode),
      stdout: stdout,
      stderr: stderr,
      onKill: () => killCount++,
    );
  }
}

RunTargetPlan get localPlan => RunTargetPlan(
  workingDirectory: '/proj',
  runtimeTarget: RuntimeTarget.local(),
  targetId: WorkspaceFolder.localTargetId,
  dialect: PathDialect.posix,
);

void main() {
  test('process executor runs command and reports exit 0', () async {
    final spawner = FakeSpawner();
    final exec = ProcessRunExecutor(spawner: spawner.call);
    final result = await exec.start(
      sessionId: 's1',
      command: 'true',
      args: const [],
      plan: localPlan,
      onOutput: (_) {},
    );
    expect(await result.exitCode, 0);
    expect(spawner.lastExecutable, 'true');
    expect(spawner.lastArguments, isEmpty);
    expect(spawner.lastWorkingDirectory, '/proj');
  });

  test('process executor forwards stdout output', () async {
    final spawner = FakeSpawner()
      ..stdout = Stream.value(utf8.encode('hello\n'));
    final exec = ProcessRunExecutor(spawner: spawner.call);
    final outputs = <ProcessRunOutput>[];
    await exec.start(
      sessionId: 's1',
      command: 'echo',
      args: const ['hi'],
      plan: localPlan,
      onOutput: outputs.add,
    );
    await Future<void>.delayed(Duration.zero);
    expect(outputs, hasLength(1));
    expect(outputs.single.sessionId, 's1');
    expect(outputs.single.category, 'stdout');
    expect(outputs.single.data, 'hello\n');
  });

  test('outputClosed waits for both output streams to end', () async {
    final stdout = StreamController<List<int>>();
    final spawner = FakeSpawner()
      ..stdout = stdout.stream
      ..stderr = Stream.value(utf8.encode('err'));
    final exec = ProcessRunExecutor(spawner: spawner.call);
    final result = await exec.start(
      sessionId: 's1',
      command: 'make',
      args: const [],
      plan: localPlan,
      onOutput: (_) {},
    );

    expect(await result.exitCode, 0);
    var closed = false;
    unawaited(result.outputClosed.then((_) => closed = true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(closed, isFalse);

    stdout.add(utf8.encode('late'));
    await stdout.close();
    await result.outputClosed;
    expect(closed, isTrue);
  });

  test('process executor stop kills the process', () async {
    final spawner = FakeSpawner();
    final exec = ProcessRunExecutor(spawner: spawner.call);
    final result = await exec.start(
      sessionId: 's1',
      command: 'sleep',
      args: const ['60'],
      plan: localPlan,
      onOutput: (_) {},
    );
    await result.stop();
    expect(spawner.killCount, 1);
  });

  test(
    'stop kills the handle before cancelling output subscriptions',
    () async {
      final events = <String>[];
      final stdout = StreamController<List<int>>(
        onCancel: () => events.add('cancel'),
      );
      final stderr = StreamController<List<int>>(
        onCancel: () => events.add('cancel'),
      );
      final exec = ProcessRunExecutor(
        spawner:
            ({
              required executable,
              required arguments,
              required workingDirectory,
              environment,
              runInShell = false,
              includeParentEnvironment = true,
            }) async => FakeProcessHandle(
              exitCode: Future<int>.value(0),
              stdout: stdout.stream,
              stderr: stderr.stream,
              onKill: () => events.add('kill'),
            ),
      );
      final result = await exec.start(
        sessionId: 's1',
        command: 'sleep',
        args: const ['60'],
        plan: localPlan,
        onOutput: (_) {},
      );

      await result.stop();

      expect(events.first, 'kill');
      expect(events.where((e) => e == 'cancel'), hasLength(2));
      await stdout.close();
      await stderr.close();
    },
  );
}
