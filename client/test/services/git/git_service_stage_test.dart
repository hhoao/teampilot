import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_service.dart';

import '../../support/fake_git_command_runner.dart';

GitRawResult _raw(String stdout) => GitRawResult(
  exitCode: 0,
  stdout: utf8.encode(stdout),
  stderr: '',
);

void main() {
  test('stagePaths runs git add -A with every path', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.stagePaths('/repo', ['a.txt', 'b.txt']);

    expect(runner.inDirCalls.single, ['add', '-A', '--', 'a.txt', 'b.txt']);
  });

  test('unstagePaths restores the index when commits exist', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.unstagePaths('/repo', ['a.txt']);

    expect(runner.inDirCalls.single, ['restore', '--staged', '--', 'a.txt']);
  });

  test('unstagePaths removes cached entries on an unborn branch', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.unstagePaths('/repo', ['a.txt'], hasCommits: false);

    expect(runner.inDirCalls.single, [
      'rm',
      '--cached',
      '-r',
      '--',
      'a.txt',
    ]);
  });

  test('stageBlob hashes text with --path and writes the index mode', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['ls-files -s -- a.txt'] = _raw(
      '100755 abc123 0\ta.txt\n',
    );
    runner.rawResponses['hash-object'] = _raw('deadbeef\n');

    await service.stageBlob('/repo', 'a.txt', 'new text\n');

    // The fake records a null stdin for the mode probe; the hash-object call
    // is the only one that pipes text.
    expect(runner.rawStdin.whereType<String>().toList(), ['new text\n']);
    expect(runner.rawCalls[1].sublist(5), [
      'hash-object',
      '-w',
      '--stdin',
      '--path',
      'a.txt',
    ]);
    expect(runner.inDirCalls.single, [
      'update-index',
      '--add',
      '--cacheinfo',
      '100755',
      'deadbeef',
      'a.txt',
    ]);
  });

  test('stageBlob falls back to the HEAD mode for a deleted file', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['ls-files -s -- gone.txt'] = _raw('');
    runner.rawResponses['ls-tree HEAD -- gone.txt'] = _raw(
      '100644 blob abc\tgone.txt\n',
    );
    runner.rawResponses['hash-object'] = _raw('deadbeef\n');

    await service.stageBlob(
      '/repo',
      'gone.txt',
      'partial\n',
      fileMissing: true,
    );

    expect(runner.inDirCalls.single, [
      'update-index',
      '--add',
      '--cacheinfo',
      '100644',
      'deadbeef',
      'gone.txt',
    ]);
  });

  test('stageBlob uses intent-to-add to learn a new file mode', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['hash-object'] = _raw('deadbeef\n');
    var lsFilesCalls = 0;
    runner.rawHandler = (args, stdin) {
      final key = args.sublist(args.indexOf('-C') + 2).join(' ');
      if (key.startsWith('ls-files -s -- new.txt')) {
        lsFilesCalls++;
        return Future.value(
          lsFilesCalls == 1
              ? _raw('')
              : _raw('100755 abc 0\tnew.txt\n'),
        );
      }
      return Future.value(null);
    };

    await service.stageBlob('/repo', 'new.txt', 'content\n');

    expect(lsFilesCalls, 2);
    expect(
      runner.rawCalls.any(
        (c) => c.sublist(5).join(' ') == 'add --intent-to-add -- new.txt',
      ),
      isTrue,
    );
    expect(runner.inDirCalls.last, [
      'update-index',
      '--add',
      '--cacheinfo',
      '100755',
      'deadbeef',
      'new.txt',
    ]);
  });

  test('stageBlob force-removes the entry for a missing, empty blob', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.stageBlob(
      '/repo',
      'a.txt',
      '',
      fileMissing: true,
    );

    expect(runner.inDirCalls.single, [
      'update-index',
      '--force-remove',
      '--',
      'a.txt',
    ]);
    expect(runner.rawCalls, isEmpty);
  });

  test('stageBlob force-removes a newly added file unstaged to empty', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.stageBlob(
      '/repo',
      'new.txt',
      '',
      removeIndexEntryWhenEmpty: true,
    );

    expect(runner.inDirCalls.single, [
      'update-index',
      '--force-remove',
      '--',
      'new.txt',
    ]);
  });

  test('stageBlob hashes an empty blob when the file still exists', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawResponses['ls-files -s -- a.txt'] = _raw(
      '100644 abc 0\ta.txt\n',
    );
    runner.rawResponses['hash-object'] = _raw('emptyhash\n');

    await service.stageBlob('/repo', 'a.txt', '');

    expect(runner.rawStdin.whereType<String>().toList(), ['']);
    expect(runner.inDirCalls.single, [
      'update-index',
      '--add',
      '--cacheinfo',
      '100644',
      'emptyhash',
      'a.txt',
    ]);
  });

  test('discardPath restores tracked paths and cleans untracked ones', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);

    await service.discardPath('/repo', 'a.txt', untracked: false);
    await service.discardPath('/repo', 'new.txt', untracked: true);

    expect(runner.inDirCalls, [
      ['restore', '--', 'a.txt'],
      ['clean', '-f', '--', 'new.txt'],
    ]);
  });
}
