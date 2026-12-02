import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_worktree_service.dart';

/// Scripts [GitCommandResult] for `git worktree add` without spawning git.
class _ScriptedGitRunner implements GitCommandRunner {
  _ScriptedGitRunner({
    this.available = true,
    this.result = const GitCommandResult(
      exitCode: 0,
      stdout: 'out',
      stderr: 'Preparing worktree',
    ),
  });

  final bool available;
  final GitCommandResult result;
  final List<String> dirs = [];
  final List<List<String>> calls = [];

  @override
  Future<bool> get isAvailable async => available;

  @override
  Future<GitCommandResult> runInDirectory(
    String dir,
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    dirs.add(dir);
    calls.add(args);
    final matches =
        args.contains('worktree') &&
        args.contains('add') &&
        args.contains('--no-track') &&
        args.contains('-b');
    if (!matches) {
      return const GitCommandResult(
        exitCode: 1,
        stdout: '',
        stderr: 'unexpected args',
      );
    }
    return result;
  }

  @override
  Future<GitRawResult> runRaw(
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    bool allowFailure = false,
    Duration? timeout,
  }) async => const GitRawResult(exitCode: 1, stdout: [], stderr: 'unused');

  @override
  Future<void> runToFile(
    List<String> args,
    String destPath, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration? timeout,
  }) async => throw UnsupportedError('runToFile');

  @override
  Future<GitCommandResult> runScript(
    String script, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    Duration? timeout,
  }) async => const GitCommandResult(exitCode: 1, stdout: '', stderr: 'unused');

  @override
  Future<GitCapability> probe() async => GitCapability.unavailable;
}

void main() {
  test('captures stderr then stdout when worktree add succeeds', () async {
    final runner = _ScriptedGitRunner();
    final svc = GitWorktreeService(runner: runner);
    final logged = await svc.addLogged(
      '/repo',
      '/wt/feat',
      branch: 'wt-abc123',
      baseRef: 'abcdef1234567890',
    );
    expect(logged.ok, isTrue);
    expect(logged.log, 'Preparing worktree\nout');
    expect(logged.log, contains('Preparing worktree'));
    expect(logged.log, contains('out'));
    expect(runner.dirs, ['/repo']);
    expect(runner.calls, [
      [
        'worktree',
        'add',
        '--no-track',
        '-b',
        'wt-abc123',
        '/wt/feat',
        'abcdef1234567890',
      ],
    ]);
  });

  test('reports failure when git exits non-zero', () async {
    final runner = _ScriptedGitRunner(
      result: const GitCommandResult(
        exitCode: 128,
        stdout: '',
        stderr: 'fatal: ...',
      ),
    );
    final svc = GitWorktreeService(runner: runner);
    final logged = await svc.addLogged(
      '/repo',
      '/wt/feat',
      branch: 'wt-abc123',
      baseRef: '',
    );
    expect(logged.ok, isFalse);
    expect(logged.log, 'fatal: ...');
    expect(logged.log, contains('fatal'));
    expect(runner.calls.single, [
      'worktree',
      'add',
      '--no-track',
      '-b',
      'wt-abc123',
      '/wt/feat',
    ]);
  });

  test('does not run git when the executable is missing', () async {
    final runner = _ScriptedGitRunner(available: false);
    final svc = GitWorktreeService(runner: runner);
    final logged = await svc.addLogged(
      '/repo',
      '/wt/feat',
      branch: 'wt-abc123',
    );
    expect(logged.ok, isFalse);
    expect(logged.log, 'git executable not found on PATH');
    expect(runner.calls, isEmpty);
  });
}
