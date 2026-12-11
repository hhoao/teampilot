import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/git/git_command_runner.dart';
import 'package:teampilot/services/git/git_service.dart';

import '../../support/fake_git_command_runner.dart';

/// Shared prefix every raw git call must carry (global flags + `-C <dir>`).
const _rawPrefix = [
  '--no-optional-locks',
  '-c',
  'core.quotePath=false',
  '-C',
  '/repo',
];

List<String> _rawArgv(List<String> spec) => [..._rawPrefix, ...spec];

GitRawResult _rawOk(String text) =>
    GitRawResult(exitCode: 0, stdout: utf8.encode(text), stderr: '');

const _rawAbsent = GitRawResult(exitCode: 1, stdout: [], stderr: '');

/// Serves [bySpec] keyed by the args after [_rawPrefix] and fails loudly on an
/// unscripted invocation, so each test pins the exact probe sequence.
Future<GitRawResult?> Function(List<String> args, String? stdinText)
_rawResponder(Map<String, GitRawResult> bySpec) =>
    (args, _) {
      expect(args.take(_rawPrefix.length).toList(), _rawPrefix);
      final spec = args.sublist(_rawPrefix.length).join(' ');
      final result = bySpec[spec];
      if (result == null) {
        throw StateError('unexpected git call: ${args.join(' ')}');
      }
      return Future.value(result);
    };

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

  test('readIndexText probes for the entry then reads the blob', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet :a.txt': _rawOk('abc123\n'),
      'cat-file blob :a.txt': _rawOk('index text\n'),
    });

    expect(await service.readIndexText('/repo', 'a.txt'), 'index text\n');
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', ':a.txt']),
      _rawArgv(['cat-file', 'blob', ':a.txt']),
    ]);
  });

  test('readIndexText returns empty text when the probe exits 1', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet :missing.txt': _rawAbsent,
    });

    expect(await service.readIndexText('/repo', 'missing.txt'), '');
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', ':missing.txt']),
    ]);
  });

  test('readIndexText throws when the probe exits unexpectedly', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet :a.txt': const GitRawResult(
        exitCode: 128,
        stdout: [],
        stderr: 'fatal: not a git repository',
      ),
    });

    await expectLater(
      service.readIndexText('/repo', 'a.txt'),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'message',
          contains('not a git repository'),
        ),
      ),
    );
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', ':a.txt']),
    ]);
  });

  test('readIndexText throws when the blob read fails after a hit', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet :a.txt': _rawOk('abc123\n'),
      'cat-file blob :a.txt': const GitRawResult(
        exitCode: 128,
        stdout: [],
        stderr: 'fatal: bad object :a.txt',
      ),
    });

    await expectLater(
      service.readIndexText('/repo', 'a.txt'),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'message',
          contains('bad object'),
        ),
      ),
    );
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', ':a.txt']),
      _rawArgv(['cat-file', 'blob', ':a.txt']),
    ]);
  });

  test('hasHeadEntry is true when both probes exit 0', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet HEAD': _rawOk('1111111\n'),
      'rev-parse --verify --quiet HEAD:a.txt': _rawOk('2222222\n'),
    });

    expect(await service.hasHeadEntry('/repo', 'a.txt'), isTrue);
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD']),
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD:a.txt']),
    ]);
  });

  test('hasHeadEntry is false when HEAD has no entry for the path', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet HEAD': _rawOk('1111111\n'),
      'rev-parse --verify --quiet HEAD:new.txt': _rawAbsent,
    });

    expect(await service.hasHeadEntry('/repo', 'new.txt'), isFalse);
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD']),
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD:new.txt']),
    ]);
  });

  test('hasHeadEntry is false on an unborn HEAD', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet HEAD': _rawAbsent,
    });

    expect(await service.hasHeadEntry('/repo', 'a.txt'), isFalse);
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD']),
    ]);
  });

  test('hasHeadEntry throws when the HEAD probe fails unexpectedly', () async {
    final runner = FakeGitCommandRunner();
    final service = GitService(runner: runner);
    runner.rawHandler = _rawResponder({
      'rev-parse --verify --quiet HEAD': const GitRawResult(
        exitCode: 128,
        stdout: [],
        stderr: 'fatal: not a git repository',
      ),
    });

    await expectLater(
      service.hasHeadEntry('/repo', 'a.txt'),
      throwsA(
        isA<GitException>().having(
          (e) => e.message,
          'message',
          contains('not a git repository'),
        ),
      ),
    );
    expect(runner.rawCalls, [
      _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD']),
    ]);
  });

  test(
    'hasHeadEntry throws when the path probe fails, so a transient error '
    'never reads as an unborn HEAD',
    () async {
      final runner = FakeGitCommandRunner();
      final service = GitService(runner: runner);
      runner.rawHandler = _rawResponder({
        'rev-parse --verify --quiet HEAD': _rawOk('1111111\n'),
        'rev-parse --verify --quiet HEAD:a.txt': const GitRawResult(
          exitCode: 128,
          stdout: [],
          stderr: 'fatal: bad object HEAD',
        ),
      });

      await expectLater(
        service.hasHeadEntry('/repo', 'a.txt'),
        throwsA(
          isA<GitException>().having(
            (e) => e.message,
            'message',
            contains('bad object'),
          ),
        ),
      );
      expect(runner.rawCalls, [
        _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD']),
        _rawArgv(['rev-parse', '--verify', '--quiet', 'HEAD:a.txt']),
      ]);
    },
  );
}
