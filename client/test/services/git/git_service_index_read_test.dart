import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_service.dart';

import '../../support/fake_git_command_runner.dart';

void main() {
  test('diffStaged runs git diff --cached with whitespace/context flags', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.inDirResponses['diff'] = const GitCommandResult(
      exitCode: 0,
      stdout: 'diff-output',
      stderr: '',
    );

    final out = await service.diffStaged(
      '/repo',
      'a.txt',
      ignoreWhitespace: true,
      fullContext: true,
    );

    expect(out, 'diff-output');
    expect(runner.inDirCalls.single, [
      'diff',
      '--cached',
      '--no-color',
      '-w',
      '-U1000000',
      '--',
      'a.txt',
    ]);
  });

  test('diffUnstaged diffs worktree vs index for tracked paths', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.inDirResponses['diff'] = const GitCommandResult(
      exitCode: 0,
      stdout: 'worktree-diff',
      stderr: '',
    );

    final out = await service.diffUnstaged('/repo', 'a.txt');

    expect(out, 'worktree-diff');
    expect(runner.inDirCalls.single, [
      'diff',
      '--no-color',
      '--',
      'a.txt',
    ]);
  });

  test('diffUnstaged uses --no-index for untracked paths', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.diffUnstaged('/repo', 'new.txt', untracked: true);

    expect(runner.inDirCalls.single, [
      'diff',
      '--no-index',
      '--no-color',
      '/dev/null',
      'new.txt',
    ]);
  });

  test('readIndexText returns the index blob text', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['show :a.txt'] = GitRawResult(
      exitCode: 0,
      stdout: utf8.encode('index text\n'),
      stderr: '',
    );

    expect(await service.readIndexText('/repo', 'a.txt'), 'index text\n');
    expect(runner.rawCalls.single, [
      '--no-optional-locks',
      '-c',
      'core.quotePath=false',
      '-C',
      '/repo',
      'show',
      ':a.txt',
    ]);
  });

  test('readIndexText returns empty text when the path is not in the index', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['show :missing.txt'] = const GitRawResult(
      exitCode: 128,
      stdout: [],
      stderr: "fatal: path 'missing.txt' does not exist (neither on disk nor in the index)",
    );

    expect(await service.readIndexText('/repo', 'missing.txt'), '');
  });

  test('readIndexText rethrows unrelated failures', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['show :a.txt'] = const GitRawResult(
      exitCode: 128,
      stdout: [],
      stderr: 'fatal: not a git repository',
    );

    expect(
      () => service.readIndexText('/repo', 'a.txt'),
      throwsA(isA<GitException>()),
    );
  });

  test('hasHeadEntry is true only when ls-tree prints an entry', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['ls-tree HEAD -- a.txt'] = GitRawResult(
      exitCode: 0,
      stdout: utf8.encode('100644 blob abc\t a.txt\n'),
      stderr: '',
    );

    expect(await service.hasHeadEntry('/repo', 'a.txt'), isTrue);

    runner.rawResponses['ls-tree HEAD -- new.txt'] = const GitRawResult(
      exitCode: 0,
      stdout: [],
      stderr: '',
    );
    expect(await service.hasHeadEntry('/repo', 'new.txt'), isFalse);
  });

  test('hasHeadEntry is false on an unborn HEAD', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['ls-tree HEAD -- a.txt'] = const GitRawResult(
      exitCode: 128,
      stdout: [],
      stderr: 'fatal: Not a valid object name HEAD',
    );

    expect(await service.hasHeadEntry('/repo', 'a.txt'), isFalse);
  });
}
