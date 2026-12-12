import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_service.dart';

import '../../support/fake_git_command_runner.dart';

void main() {
  test('commit runs a plain git commit with the message', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.commit('/repo', 'feat: index');

    expect(runner.inDirCalls.single, ['commit', '-m', 'feat: index']);
  });

  test('diffStagedPaths diffs only the index against HEAD', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.inDirResponses['diff'] = const GitCommandResult(
      exitCode: 0,
      stdout: 'staged-diff',
      stderr: '',
    );

    final out = await service.diffStagedPaths('/repo', ['a.txt', 'b.txt']);

    expect(out, 'staged-diff');
    expect(runner.inDirCalls.single, [
      'diff',
      '--cached',
      '--no-color',
      '--',
      'a.txt',
      'b.txt',
    ]);
  });

  test('diffStagedPaths returns empty text for an empty path list', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    expect(await service.diffStagedPaths('/repo', const []), '');
    expect(runner.inDirCalls, isEmpty);
  });
}
