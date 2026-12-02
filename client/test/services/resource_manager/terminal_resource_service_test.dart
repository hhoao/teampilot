import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/resource_manager/terminal_resource_service.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('starts a launcher, resolves the daemon pid, and reuses it', () async {
    final calls = <List<String>>[];
    final service = TerminalResourceService(
      runCommand:
          (
            executable,
            arguments, {
            required timeout,
            required keepAlive,
          }) async {
            calls.add([executable, ...arguments]);
            if (arguments.first == '--service-start') {
              return const TerminalResourceCommandResult(exitCode: 0);
            }
            if (arguments.first == '--service-status') {
              return const TerminalResourceCommandResult(
                exitCode: 0,
                stdout: '服务任务进程号：4242\n',
              );
            }
            return const TerminalResourceCommandResult(exitCode: 0);
          },
      isProcessAlive: (_) => true,
    );

    final pid = await service.ensureStarted(
      _doubaoSpec,
      executable: '/bin/doubao',
    );
    expect(pid, 4242);
    expect(calls, [
      ['/bin/doubao', '--service-start'],
      ['/bin/doubao', '--service-status'],
    ]);
    expect(service.resources.single.id, 'doubao-shared');
    expect(service.resources.single.displayName, '豆包共享服务');
    expect(service.resources.single.pid, 4242);

    final again = await service.ensureStarted(
      _doubaoSpec,
      executable: '/bin/doubao',
    );
    expect(again, 4242);
    expect(calls.length, 2);
  });

  test(
    'a second start is still observed when the launcher reports conflict',
    () async {
      final service = TerminalResourceService(
        runCommand:
            (
              executable,
              arguments, {
              required timeout,
              required keepAlive,
            }) async {
              if (arguments.first == '--service-start') {
                return const TerminalResourceCommandResult(
                  exitCode: 7,
                  stderr: 'conflict: 服务任务已在运行',
                );
              }
              return const TerminalResourceCommandResult(
                exitCode: 0,
                stdout: '服务任务进程号：99\n',
              );
            },
        isProcessAlive: (_) => true,
      );

      expect(
        await service.ensureStarted(_doubaoSpec, executable: 'doubao'),
        99,
      );
    },
  );

  test('stop runs the declared stop command and clears the row', () async {
    final calls = <List<String>>[];
    final service = TerminalResourceService(
      runCommand:
          (
            executable,
            arguments, {
            required timeout,
            required keepAlive,
          }) async {
            calls.add([executable, ...arguments]);
            if (arguments.first == '--service-status') {
              return const TerminalResourceCommandResult(
                exitCode: 0,
                stdout: '服务任务进程号：77\n',
              );
            }
            return const TerminalResourceCommandResult(exitCode: 0);
          },
      isProcessAlive: (_) => true,
    );

    await service.ensureStarted(_doubaoSpec, executable: '/bin/doubao');
    await service.stop('doubao-shared');

    expect(calls.last, ['/bin/doubao', '--service-stop']);
    expect(service.resources, isEmpty);
  });

  test('a foreground launcher records the child pid', () async {
    final service = TerminalResourceService(
      runCommand:
          (
            executable,
            arguments, {
            required timeout,
            required keepAlive,
          }) async {
            expect(keepAlive, isTrue);
            return const TerminalResourceCommandResult(exitCode: 0, pid: 555);
          },
      isProcessAlive: (_) => true,
    );
    const spec = HostedTerminalResourceSpec(
      id: 'foreground',
      displayName: 'Foreground service',
      arguments: ['serve'],
    );

    expect(await service.ensureStarted(spec, executable: '/bin/serve'), 555);
  });

  test('retries status while the daemon is still starting', () async {
    var statusCalls = 0;
    final service = TerminalResourceService(
      runCommand:
          (
            executable,
            arguments, {
            required timeout,
            required keepAlive,
          }) async {
            if (arguments.first == '--service-status') {
              statusCalls++;
              return TerminalResourceCommandResult(
                exitCode: 0,
                stdout: statusCalls < 2 ? '服务任务状态：正在启动' : '服务任务进程号：88\n',
              );
            }
            return const TerminalResourceCommandResult(exitCode: 0);
          },
      isProcessAlive: (_) => true,
    );

    expect(await service.ensureStarted(_doubaoSpec, executable: 'doubao'), 88);
    expect(statusCalls, 2);
  });
}

const _doubaoSpec = HostedTerminalResourceSpec(
  id: 'doubao-shared',
  displayName: '豆包共享服务',
  arguments: ['--service-start'],
  stopArguments: ['--service-stop'],
  statusArguments: ['--service-status'],
  parsePid: _parsePid,
);

int? _parsePid(String output) {
  final match = RegExp(r'(?:进程号|PID|pid)[^0-9]*(\d+)').firstMatch(output);
  return match == null ? null : int.tryParse(match.group(1)!);
}
