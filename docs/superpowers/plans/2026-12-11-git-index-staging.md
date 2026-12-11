# Git Index Staging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give TeamPilot VS Code/Orca-style source control: a real git index, staged/changes/unversioned sections, and edit / stage / unstage / revert at file and hunk level from both the source-control panel and the diff page.

**Architecture:** Add index-level primitives to `GitService` (`diff --cached`, `diff`, `show :path`, `hash-object` + `update-index`, `restore --staged`), a pure right-to-left hunk applier, and migrate `GitCubit` from an IDEA-style checkbox selection model to the real index. Then render three true sections in the panel and wire `DiffGitActions` into the diff toolbar, hunk gutters/rail, and the diff right-click menu.

**Tech Stack:** Flutter (`client/`), flutter_bloc Cubit, `material_ui` / `shared_ui`, `re_editor`, slang l10n, `dart:io` subprocess git.

## Global Constraints

- Never invoke `flutter test` directly. Run `cd client && dart run tool/run_tests.dart <paths>`.
- Inner loop: `cd client && flutter analyze <touched files>` plus the test file(s) covering the change. Do **not** run the full suite per task.
- Full suite (before delivery only): `cd client && dart run tool/run_tests.dart` (background).
- l10n is slang-based: edit `client/lib/i18n/<feature>_en.i18n.json` / `_zh.i18n.json`, then `cd client && dart run tool/generate_l10n.dart`. Never use build_runner.
- User-facing errors go through l10n; diagnostics through `AppLogger`; no `print`.
- Production code must not use `Directory.current` for workspace roots; use injected `Filesystem` / `RuntimeContext`.
- Mock subprocess and filesystem through constructor injection; never spawn real git in tests.
- Keep `services/chat/` untouched. Do not refactor unrelated files.
- After each task: `git add` the listed files and commit with the given message.

## File Structure

| File | Responsibility |
|------|----------------|
| `client/lib/services/git/git_service.dart` | Index/staging git primitives; remove path-restricted commit |
| `client/lib/services/diff/diff_hunk_applier.dart` | Pure left→right and right→left hunk application |
| `client/lib/models/diff_identity.dart` | `ScmDiffMode.unversioned`, runtime `repoRoot`/`targetId` |
| `client/lib/models/git_operation.dart` | `stage`, `unstage` operations |
| `client/lib/services/git/git_changes_visible_rows.dart` | Three-section projection (staged / changes / unversioned) |
| `client/lib/cubits/git_cubit.dart` | Index state, stage/unstage/hunk ops, commit from index |
| `client/lib/cubits/editor_cubit.dart` | `discardDiffEdits`, `closeDiffsForPath`, `reloadWritableDiffFromDisk` |
| `client/lib/widgets/git/git_changes_tree_list.dart` | Render three sections with real index checkboxes |
| `client/lib/widgets/git/git_source_control_panel.dart` | Open staged/unstaged diffs, commit gating, row selection |
| `client/lib/widgets/git/git_context_menu.dart` | Stage/Unstage labels; nullable discard |
| `client/lib/widgets/diff/diff_git_actions.dart` | Action bundle shared by toolbar/body |
| `client/lib/widgets/diff/diff_hunk_action_gutter.dart` | `+` / `>>` / `−` hunk controls |
| `client/lib/widgets/diff/diff_toolbar.dart` | File-level stage/unstage/discard buttons |
| `client/lib/widgets/diff/side_by_side_diff_view.dart` | Hunk action gutter in the ribbon |
| `client/lib/widgets/diff/unified_diff_view.dart` | Hunk action rail before the overview ruler |
| `client/lib/widgets/diff/diff_viewer.dart` | Forward `gitActions` + secondary tap |
| `client/lib/widgets/workbench/file_diff_surface_toggle.dart` | `resolveScmDiffContext`, path-context-safe relative path |
| `client/lib/widgets/file_tree/file_path_operations.dart` | Reusable rename/delete/run-op helpers |
| `client/lib/widgets/file_tree/file_tree_context_menu.dart` | Use the extracted helpers |
| `client/lib/widgets/diff/diff_context_menu.dart` | Diff right-click menu |
| `client/lib/pages/workbench/diff_editor_surface.dart` | Wire git actions, dirty guard, reload, menu |

---

### Task 1: GitService read/diff primitives

**Files:**
- Modify: `client/lib/services/git/git_service.dart` (add methods after `diffAgainstHead` / `_runDiff`)
- Create: `client/test/support/fake_git_command_runner.dart`
- Test: `client/test/services/git/git_service_index_read_test.dart`

**Interfaces:**
- Consumes: `GitCommandRunner.runInDirectory`, `GitCommandRunner.runRaw`, `gitGlobalFlags`.
- Produces:
  ```dart
  Future<String> diffStaged(String dir, String relativePath, {bool ignoreWhitespace = false, bool fullContext = false});
  Future<String> diffUnstaged(String dir, String relativePath, {bool ignoreWhitespace = false, bool fullContext = false, bool untracked = false});
  Future<String> readIndexText(String dir, String relativePath);
  Future<bool> hasHeadEntry(String dir, String relativePath);
  ```

- [ ] **Step 1: Write the failing service tests**

Create `client/test/services/git/git_service_index_read_test.dart`:

```dart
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
```

Create `client/test/support/fake_git_command_runner.dart`:

```dart
import 'dart:convert';

import 'package:teampilot/services/git/git_command_runner.dart';

/// Records git invocations and returns scripted results.
///
/// `runInDirectory` matches by the args joined with spaces (prefix match);
/// `runRaw` matches by the args after `-C <dir>` (prefix match, so a `show :x`
/// key works). Set [rawHandler] when a test needs order-dependent responses;
/// returning null falls through to [rawResponses].
class FakeGitCommandRunner implements GitCommandRunner {
  final Map<String, GitCommandResult> inDirResponses = {};
  final Map<String, GitRawResult> rawResponses = {};
  final List<List<String>> inDirCalls = [];
  final List<List<String>> rawCalls = [];
  final List<String?> rawStdin = [];
  Future<GitRawResult?> Function(List<String> args, String? stdinText)?
  rawHandler;

  @override
  Future<bool> get isAvailable async => true;

  @override
  Future<GitCommandResult> runInDirectory(
    String dir,
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    inDirCalls.add(args);
    final key = args.join(' ');
    for (final entry in inDirResponses.entries) {
      if (key.startsWith(entry.key)) return entry.value;
    }
    return const GitCommandResult(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  Future<GitRawResult> runRaw(
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    bool allowFailure = false,
    Duration? timeout,
  }) async {
    rawCalls.add(args);
    rawStdin.add(stdinText);
    final handled = await rawHandler?.call(args, stdinText);
    if (handled != null) return handled;
    final cIndex = args.indexOf('-C');
    final key = args.sublist(cIndex + 2).join(' ');
    for (final entry in rawResponses.entries) {
      if (key.startsWith(entry.key)) return entry.value;
    }
    return const GitRawResult(exitCode: 0, stdout: [], stderr: '');
  }

  @override
  Future<void> runToFile(
    List<String> args,
    String destPath, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration? timeout,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<GitCommandResult> runScript(
    String script, {
    String? workingDirectory,
    Map<String, String>? environment,
    String? stdinText,
    Duration? timeout,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<GitCapability> probe() async => GitCapability.unavailable;
}

String decodeRaw(GitRawResult result) =>
    utf8.decode(result.stdout, allowMalformed: true);
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_index_read_test.dart`
Expected: FAIL — `diffStaged`, `diffUnstaged`, `readIndexText`, `hasHeadEntry` are not defined.

- [ ] **Step 3: Implement the primitives**

Add after `diffAgainstHead` in `client/lib/services/git/git_service.dart`:

```dart
  /// Index vs HEAD for [relativePath] (`git diff --cached`).
  Future<String> diffStaged(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
  }) {
    return _runDiff(dir, [
      'diff',
      '--cached',
      '--no-color',
      if (ignoreWhitespace) '-w',
      if (fullContext) '-U1000000',
      '--',
      relativePath,
    ]);
  }

  /// Worktree vs index for [relativePath] (`git diff`). Untracked paths diff
  /// against `/dev/null` via `--no-index`.
  Future<String> diffUnstaged(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) {
    if (untracked) {
      return _runDiff(dir, [
        'diff',
        '--no-index',
        '--no-color',
        if (ignoreWhitespace) '-w',
        if (fullContext) '-U1000000',
        '/dev/null',
        relativePath,
      ]);
    }
    return _runDiff(dir, [
      'diff',
      '--no-color',
      if (ignoreWhitespace) '-w',
      if (fullContext) '-U1000000',
      '--',
      relativePath,
    ]);
  }

  Future<GitRawResult> _runRaw(
    String dir,
    List<String> args, {
    String? stdinText,
    bool allowFailure = false,
  }) async {
    final result = await _runner.runRaw(
      [...gitGlobalFlags, '-C', dir, ...args],
      stdinText: stdinText,
      allowFailure: allowFailure,
    );
    if (!result.succeeded && !allowFailure) {
      final detail = result.stderr.trim().isEmpty
          ? 'git ${args.first} failed'
          : result.stderr.trim();
      throw GitException(detail);
    }
    return result;
  }

  String _decodeRaw(GitRawResult result) =>
      utf8.decode(result.stdout, allowMalformed: true);

  /// Index text for [relativePath]. Returns `''` when the path has no index
  /// entry (untracked/new file); unrelated git failures throw.
  Future<String> readIndexText(String dir, String relativePath) async {
    final result = await _runRaw(
      dir,
      ['show', ':$relativePath'],
      allowFailure: true,
    );
    if (result.succeeded) return _decodeRaw(result);
    final stderr = result.stderr.trim();
    final lower = stderr.toLowerCase();
    if (lower.contains('does not exist') ||
        lower.contains('exists on disk, but not in')) {
      return '';
    }
    throw GitException(stderr.isEmpty ? 'git show failed' : stderr);
  }

  /// True when HEAD records an entry for [relativePath]. False on an unborn
  /// branch (HEAD cannot be resolved).
  Future<bool> hasHeadEntry(String dir, String relativePath) async {
    final result = await _runRaw(
      dir,
      ['ls-tree', 'HEAD', '--', relativePath],
      allowFailure: true,
    );
    return result.succeeded && _decodeRaw(result).trim().isNotEmpty;
  }
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_index_read_test.dart`
Expected: PASS (8 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/git/git_service.dart client/test/services/git/git_service_index_read_test.dart client/test/support/fake_git_command_runner.dart
git commit -m "feat(git): add index/worktree diff and index-text primitives"
```

---

### Task 2: GitService stage / unstage / stageBlob / discardPath

**Files:**
- Modify: `client/lib/services/git/git_service.dart` (after `discardFolder`)
- Test: `client/test/services/git/git_service_stage_test.dart`

**Interfaces:**
- Consumes: Task 1's `_runRaw`, `_decodeRaw`, and `GitException`.
- Produces:
  ```dart
  Future<void> stagePaths(String dir, List<String> paths);
  Future<void> unstagePaths(String dir, List<String> paths, {bool hasCommits = true});
  Future<void> stageBlob(String dir, String relativePath, String text, {bool fileMissing = false, bool removeIndexEntryWhenEmpty = false});
  Future<void> discardPath(String dir, String relativePath, {required bool untracked});
  ```

- [ ] **Step 1: Write the failing tests**

Create `client/test/services/git/git_service_stage_test.dart`:

```dart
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

    expect(runner.rawStdin, ['new text\n']);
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

    expect(runner.rawStdin, ['']);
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
```

> Note: the intent-to-add test above deliberately asserts the command sequence with the `100644` fallback because the shared fake matches by prefix, not call order. It is deterministic: `FakeGitCommandRunner` returns `''` for both `ls-files` calls.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_stage_test.dart`
Expected: FAIL — the four new methods are undefined.

- [ ] **Step 3: Implement stage/unstage/stageBlob/discardPath**

Add after `discardFolder` in `client/lib/services/git/git_service.dart`:

```dart
  /// Stages [paths]. `-A` records additions, modifications and deletions.
  Future<void> stagePaths(String dir, List<String> paths) async {
    if (paths.isEmpty) return;
    await _run(dir, ['add', '-A', '--', ...paths]);
  }

  /// Unstages [paths]. On an unborn branch `git restore --staged` has no HEAD
  /// to restore from, so entries are removed from the index directly.
  Future<void> unstagePaths(
    String dir,
    List<String> paths, {
    bool hasCommits = true,
  }) async {
    if (paths.isEmpty) return;
    if (hasCommits) {
      await _run(dir, ['restore', '--staged', '--', ...paths]);
    } else {
      await _run(dir, ['rm', '--cached', '-r', '--', ...paths]);
    }
  }

  /// Writes [text] into the index for [relativePath]. Used for hunk-level
  /// staging: callers compute the new index text and hand it over as one blob.
  ///
  /// [fileMissing] marks a worktree deletion (all content removed). Combined
  /// with an empty [text] it removes the index entry, which is how a deletion
  /// is staged. [removeIndexEntryWhenEmpty] does the same for a newly added
  /// file whose last staged hunk was unstaged.
  Future<void> stageBlob(
    String dir,
    String relativePath,
    String text, {
    bool fileMissing = false,
    bool removeIndexEntryWhenEmpty = false,
  }) async {
    if (text.isEmpty &&
        (fileMissing || removeIndexEntryWhenEmpty)) {
      await _run(dir, ['update-index', '--force-remove', '--', relativePath]);
      return;
    }
    final mode = await _indexModeFor(dir, relativePath);
    final hashed = await _runRaw(
      dir,
      ['hash-object', '-w', '--stdin', '--path', relativePath],
      stdinText: text,
    );
    final hash = _decodeRaw(hashed).trim();
    if (hash.isEmpty) throw GitException('git hash-object returned no hash');
    await _run(dir, [
      'update-index',
      '--add',
      '--cacheinfo',
      mode,
      hash,
      relativePath,
    ]);
  }

  /// Index mode → HEAD mode → intent-to-add mode → `100644`.
  Future<String> _indexModeFor(String dir, String relativePath) async {
    final indexed = await _runRaw(
      dir,
      ['ls-files', '-s', '--', relativePath],
      allowFailure: true,
    );
    final fromIndex = _firstMode(_decodeRaw(indexed));
    if (fromIndex != null) return fromIndex;

    final head = await _runRaw(
      dir,
      ['ls-tree', 'HEAD', '--', relativePath],
      allowFailure: true,
    );
    final fromHead = _firstMode(_decodeRaw(head));
    if (fromHead != null) return fromHead;

    await _runRaw(
      dir,
      ['add', '--intent-to-add', '--', relativePath],
      allowFailure: true,
    );
    final intent = await _runRaw(
      dir,
      ['ls-files', '-s', '--', relativePath],
      allowFailure: true,
    );
    return _firstMode(_decodeRaw(intent)) ?? '100644';
  }

  static String? _firstMode(String out) {
    final trimmed = out.trim();
    if (trimmed.isEmpty) return null;
    final mode = trimmed.split(RegExp(r'\s+')).first;
    return RegExp(r'^\d{6}$').hasMatch(mode) ? mode : null;
  }

  /// Discards changes for one path: `git restore` for tracked files,
  /// `git clean -f` for untracked files.
  Future<void> discardPath(
    String dir,
    String relativePath, {
    required bool untracked,
  }) {
    if (untracked) {
      return _run(dir, ['clean', '-f', '--', relativePath]);
    }
    return _run(dir, ['restore', '--', relativePath]);
  }
```

Then delete the old `discard(String dir, GitFileChange change)` method (its only caller moves to `discardPath` in Task 8).

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_stage_test.dart`
Expected: PASS (10 tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/git/git_service.dart client/test/services/git/git_service_stage_test.dart
git commit -m "feat(git): add stage, unstage, blob and discard index primitives"
```

---

### Task 3: `diffStagedPaths` (additive)

**Files:**
- Modify: `client/lib/services/git/git_service.dart` (add after `diffSelectedPaths`)
- Test: `client/test/services/git/git_service_commit_index_test.dart`

**Interfaces:**
- Consumes: `_runDiff`, `_diffPromptMaxChars`.
- Produces:
  ```dart
  Future<String> diffStagedPaths(String dir, List<String> paths);
  ```
- Keeps `commitSelected`, `diffSelectedPaths` and `commitAmend(dir, message, paths)` so `GitCubit` keeps compiling. Task 8 removes the path-restricted APIs once the cubit stops calling them.

- [ ] **Step 1: Write the failing tests**

Create `client/test/services/git/git_service_commit_index_test.dart`:

```dart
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
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_commit_index_test.dart`
Expected: FAIL — `diffStagedPaths` is undefined.

- [ ] **Step 3: Add `diffStagedPaths`**

In `client/lib/services/git/git_service.dart`, add after `diffSelectedPaths`:

```dart
  /// Concatenated index-vs-HEAD diffs for [paths], used to build a commit
  /// message prompt from exactly what will be committed. Truncated to
  /// [_diffPromptMaxChars].
  Future<String> diffStagedPaths(String dir, List<String> paths) async {
    if (paths.isEmpty) return '';
    final joined = await _runDiff(dir, [
      'diff',
      '--cached',
      '--no-color',
      '--',
      ...paths,
    ]);
    if (joined.length > _diffPromptMaxChars) {
      return '${joined.substring(0, _diffPromptMaxChars)}\n[diff truncated: '
          '${joined.length - _diffPromptMaxChars} more characters]';
    }
    return joined;
  }
```

Leave `commitSelected`, `diffSelectedPaths` and `commitAmend` untouched.

- [ ] **Step 4: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_service_commit_index_test.dart test/services/git/git_service_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/git/git_service.dart client/test/services/git/git_service_commit_index_test.dart client/test/services/git/git_service_test.dart
git commit -m "feat(git): commit from the index and drop path-restricted commits"
```

---

### Task 4: `DiffHunkApplier.applyRightToLeft`

**Files:**
- Modify: `client/lib/services/diff/diff_hunk_applier.dart`
- Test: `client/test/services/diff/diff_hunk_applier_test.dart`

**Interfaces:**
- Consumes: `DiffResult`, `DiffBlock`, `DiffRow`, existing `_splitLines`.
- Produces:
  ```dart
  static String DiffHunkApplier.applyRightToLeft({
    required DiffResult result,
    required DiffBlock block,
    required String leftFileText,
    bool? preferTrailingNewline,
  });
  ```

- [ ] **Step 1: Write the failing tests**

Append to `client/test/services/diff/diff_hunk_applier_test.dart` inside `main()`:

```dart
  group('applyRightToLeft', () {
    test('replaces a modified left line with the right line', () {
      final result = computeLineDiff('a\nb\nc\n', 'a\nB\nc\n');
      final block = result.blocks.single;

      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: block,
        leftFileText: 'a\nb\nc\n',
      );

      expect(out, 'a\nB\nc\n');
    });

    test('inserts an added right line at the left-side insertion point', () {
      final result = computeLineDiff('a\nc\n', 'a\nb\nc\n');
      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: result.blocks.single,
        leftFileText: 'a\nc\n',
      );

      expect(out, 'a\nb\nc\n');
    });

    test('removes deleted left lines', () {
      final result = computeLineDiff('a\nb\nc\n', 'a\nc\n');
      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: result.blocks.single,
        leftFileText: 'a\nb\nc\n',
      );

      expect(out, 'a\nc\n');
    });

    test('preserves a trailing newline', () {
      final result = computeLineDiff('a\nb\n', 'a\nB\n');
      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: result.blocks.single,
        leftFileText: 'a\nb\n',
      );

      expect(out, 'a\nB\n');
      expect(out.endsWith('\n'), isTrue);
    });

    test('honors preferTrailingNewline when the target adds a new file', () {
      final result = computeLineDiff('', 'x\n');
      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: result.blocks.single,
        leftFileText: '',
        preferTrailingNewline: true,
      );

      expect(out, 'x\n');
    });

    test('normalizes CRLF left text', () {
      final result = computeLineDiff('a\nb\nc\n', 'a\nB\nc\n');
      final out = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: result.blocks.single,
        leftFileText: 'a\r\nb\r\nc\r\n',
      );

      expect(out, 'a\nB\nc\n');
    });

    test('rejects a block outside the result', () {
      final result = computeLineDiff('a\n', 'b\n');
      expect(
        () => DiffHunkApplier.applyRightToLeft(
          result: result,
          block: const DiffBlock(startRow: 0, endRow: 99, kind: DiffRowKind.modify),
          leftFileText: 'a\n',
        ),
        throwsStateError,
      );
    });
  });
```

Add `import 'package:teampilot/services/diff/diff_engine.dart';` if the test file does not already import it (it does — keep it).

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/diff/diff_hunk_applier_test.dart`
Expected: FAIL — `applyRightToLeft` is not defined.

- [ ] **Step 3: Implement `applyRightToLeft`**

Add to `DiffHunkApplier` in `client/lib/services/diff/diff_hunk_applier.dart`:

```dart
  /// Replace the left-file span covered by [block] with the block's right
  /// lines. Used to stage a worktree hunk into the index.
  static String applyRightToLeft({
    required DiffResult result,
    required DiffBlock block,
    required String leftFileText,
    bool? preferTrailingNewline,
  }) {
    if (block.startRow < 0 ||
        block.endRow > result.rows.length ||
        block.startRow >= block.endRow) {
      throw StateError('DiffBlock out of range: $block');
    }

    final slice = result.rows.sublist(block.startRow, block.endRow);
    final rightLines = <String>[
      for (final row in slice)
        if (row.hasRight) row.rightText!,
    ];
    final leftNos = [
      for (final row in slice)
        if (row.hasLeft) row.leftLineNo!,
    ];

    final normalized = leftFileText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final leftLines = _splitLines(normalized);
    final hadTrailingNl =
        preferTrailingNewline ??
        (normalized.isNotEmpty && normalized.endsWith('\n'));

    final int startIdx;
    final int endIdx;
    if (leftNos.isEmpty) {
      startIdx = _leftInsertionIndex(result.rows, block.startRow);
      endIdx = startIdx;
    } else {
      startIdx = leftNos.reduce((a, b) => a < b ? a : b) - 1;
      endIdx = leftNos.reduce((a, b) => a > b ? a : b);
    }

    final out = <String>[
      ...leftLines.sublist(0, startIdx),
      ...rightLines,
      ...leftLines.sublist(endIdx),
    ];
    if (out.isEmpty) return '';
    final body = out.join('\n');
    return hadTrailingNl ? '$body\n' : body;
  }
```

Add at file scope next to `_insertionIndex`:

```dart
/// 0-based index into left file lines where a pure-insert block goes.
int _leftInsertionIndex(List<DiffRow> rows, int blockStart) {
  for (var i = blockStart - 1; i >= 0; i--) {
    final row = rows[i];
    if (row.hasLeft) return row.leftLineNo!;
  }
  return 0;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/services/diff/diff_hunk_applier_test.dart`
Expected: PASS (existing + 6 new tests).

- [ ] **Step 5: Commit**

```bash
git add client/lib/services/diff/diff_hunk_applier.dart client/test/services/diff/diff_hunk_applier_test.dart
git commit -m "feat(diff): apply diff blocks right-to-left for index staging"
```

---

### Task 5: `ScmDiffMode.unversioned` and runtime identity fields

**Files:**
- Modify: `client/lib/models/diff_identity.dart`
- Modify: `client/lib/cubits/workbench/workbench_tab.dart:105-111`
- Test: `client/test/models/diff_identity_test.dart`

**Interfaces:**
- Consumes: nothing new.
- Produces:
  ```dart
  enum ScmDiffMode { staged, unstaged, unversioned, changes }

  final class ScmDiffIdentity extends DiffIdentity {
    const ScmDiffIdentity(
      String absolutePath,
      ScmDiffMode mode, {
      String? repoRoot,
      String? targetId,
    });
    final String? repoRoot;   // runtime-only; not in storageKey
    final String? targetId;   // runtime-only; not in storageKey
  }
  ```
- `isWritableWorkingTree` is true for `unstaged` **and** `unversioned` (an untracked file's right side is the working tree).

- [ ] **Step 1: Write the failing tests**

Append to `client/test/models/diff_identity_test.dart`:

```dart
  test('unversioned mode is a writable working-tree diff', () {
    const identity = ScmDiffIdentity(
      '/repo/new.dart',
      ScmDiffMode.unversioned,
      repoRoot: '/repo',
      targetId: 'local',
    );
    expect(identity.isWritableWorkingTree, isTrue);
    expect(identity.storageKey, '/repo/new.dart::scm.unversioned');
  });

  test('runtime fields do not change the storage key but do affect equality', () {
    const a = ScmDiffIdentity('/repo/a.dart', ScmDiffMode.unstaged);
    const b = ScmDiffIdentity(
      '/repo/a.dart',
      ScmDiffMode.unstaged,
      repoRoot: '/repo',
      targetId: 'local',
    );
    expect(a.storageKey, b.storageKey);
    expect(a, isNot(b));
  });

  test('unversioned identity round-trips through parseStorageKey', () {
    const identity = ScmDiffIdentity('/repo/new.dart', ScmDiffMode.unversioned);
    final parsed = DiffIdentity.parseStorageKey(identity.storageKey);
    expect(parsed, isA<ScmDiffIdentity>());
    expect((parsed! as ScmDiffIdentity).mode, ScmDiffMode.unversioned);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/models/diff_identity_test.dart`
Expected: FAIL — `unversioned` is not a `ScmDiffMode` value.

- [ ] **Step 3: Implement the mode and fields**

In `client/lib/models/diff_identity.dart`:

1. Add to the enum, after `unstaged`:

```dart
  /// Untracked file (`git diff --no-index /dev/null <path>`); the right side
  /// is still the working tree, so the diff stays editable.
  unversioned,
```

2. Replace `ScmDiffIdentity` with:

```dart
final class ScmDiffIdentity extends DiffIdentity {
  const ScmDiffIdentity(
    this.absolutePath,
    this.mode, {
    this.repoRoot,
    this.targetId,
  });

  @override
  final String absolutePath;

  final ScmDiffMode mode;

  /// Repo root and workspace target captured at open time so restored tabs can
  /// reload the diff without the surrounding widget tree. Runtime-only: they
  /// are excluded from [storageKey] and from tab identity.
  final String? repoRoot;
  final String? targetId;

  @override
  String get storageKey => '${_keyPath(absolutePath)}::scm.${mode.name}';

  @override
  bool get isWritableWorkingTree =>
      mode == ScmDiffMode.unstaged || mode == ScmDiffMode.unversioned;

  @override
  List<Object?> get props => [absolutePath, mode, repoRoot, targetId];
}
```

3. In `client/lib/cubits/workbench/workbench_tab.dart`, add the missing switch arm:

```dart
      ScmDiffMode.unversioned => false,
```

inside `diffStaged`'s switch, before `_ => null`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd client && dart run tool/run_tests.dart test/models/diff_identity_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add client/lib/models/diff_identity.dart client/lib/cubits/workbench/workbench_tab.dart client/test/models/diff_identity_test.dart
git commit -m "feat(diff): add unversioned mode and runtime identity fields"
```

---

### Task 6: Three-section projection and index-backed `GitState`

**Files:**
- Modify: `client/lib/services/git/git_changes_visible_rows.dart:219-300`
- Modify: `client/lib/cubits/git_cubit.dart` (`GitState`, `_publish`, `setRepoRoot`, `_runRefresh`, selection ops, `discardFolder`, `commit`, `generateCommitMessage`)
- Modify: `client/lib/widgets/git/git_source_control_panel.dart:1052,1186` (staged gate only; tree wiring lands in Task 9)
- Test: `client/test/services/git/git_changes_visible_rows_test.dart` (full rewrite)
- Test: `client/test/cubits/git_cubit_test.dart`

**Interfaces:**
- Consumes: `GitFileChange.staged` (already set from the real index by status parsing), `GitRepoStatus.staged/unstaged/hasCommits`.
- Produces:
  ```dart
  enum GitChangesSection { staged, changes, unversioned }

  class GitChangesSections {
    final GitChangesTreeViewData staged;
    final GitChangesTreeViewData changes;
    final GitChangesTreeViewData unversioned;
  }

  GitChangesSections visibleGitChangesSections({
    required List<GitFileChange> staged,
    required List<GitFileChange> unstaged,
    required Set<String> expandedFolderPaths,
  });

  GitChangesTreeViewData visibleGitChangesTreeView({
    required List<GitFileChange> changes,
    required Set<String> expandedFolderPaths,
  });

  // GitState: `selectedPaths` removed; `stagedTreeView` added.
  ```
- `mergeGitChangesByPath` is deleted: it exists only to hide staged/unstaged duplicates, which the three sections now show separately.

- [ ] **Step 1: Rewrite the visible-rows tests**

Replace `client/test/services/git/git_changes_visible_rows_test.dart` with:

```dart
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/models/git_status.dart';
import 'package:teampilot/services/git/git_changes_visible_rows.dart';

GitFileChange change(
  String path, {
  bool staged = false,
  GitChangeKind kind = GitChangeKind.modified,
}) => GitFileChange(path: path, kind: kind, staged: staged);

void main() {
  test('sections keep staged and unstaged rows separate', () {
    final sections = visibleGitChangesSections(
      staged: [change('a.txt', staged: true)],
      unstaged: [change('a.txt'), change('b.txt')],
      expandedFolderPaths: const {},
    );
    expect(
      sections.staged.rows.map((r) => r.change!.path),
      ['a.txt'],
    );
    expect(
      sections.changes.rows.map((r) => r.change!.path),
      ['a.txt', 'b.txt'],
    );
    expect(sections.staged.allSelected, isTrue);
    expect(sections.changes.noneSelected, isTrue);
  });

  test('untracked files split into the unversioned section', () {
    final sections = visibleGitChangesSections(
      staged: const [],
      unstaged: [
        change('tracked.dart'),
        change('new.ts', kind: GitChangeKind.untracked),
      ],
      expandedFolderPaths: const {},
    );
    expect(
      sections.changes.rows.map((r) => r.change!.path),
      ['tracked.dart'],
    );
    expect(
      sections.unversioned.rows.map((r) => r.change!.path),
      ['new.ts'],
    );
    expect(sections.changes.totalCount, 1);
    expect(sections.unversioned.totalCount, 1);
  });

  test('checkbox state is the real index flag, not a projection', () {
    final sections = visibleGitChangesSections(
      staged: [change('b.txt', staged: true)],
      unstaged: [change('a.txt'), change('b.txt')],
      expandedFolderPaths: const {},
    );
    final stagedB = sections.staged.rows.single.change!;
    final changesB = sections.changes.rows.firstWhere(
      (r) => r.change!.path == 'b.txt',
    ).change!;
    final changesA = sections.changes.rows.firstWhere(
      (r) => r.change!.path == 'a.txt',
    ).change!;
    expect(stagedB.staged, isTrue);
    expect(changesB.staged, isFalse);
    expect(changesA.staged, isFalse);
  });

  test('folder tri-state counts come from the real index flag', () {
    final sections = visibleGitChangesSections(
      staged: [
        change('domain/Foo.java', staged: true),
        change('domain/core/Bar.java', staged: true),
      ],
      unstaged: [
        change('domain/Foo.java'),
        change('domain/core/Bar.java'),
      ],
      expandedFolderPaths: const {'domain', 'domain/core'},
    );
    final stagedFolders = sections.staged.rows.where((r) => r.isFolder);
    expect(
      stagedFolders.every((r) => r.subtreeSelectedCount == r.subtreeTotalCount),
      isTrue,
    );
    final changesFolders = sections.changes.rows.where((r) => r.isFolder);
    expect(changesFolders.every((r) => r.subtreeSelectedCount == 0), isTrue);
  });

  test('min content width accounts for checkbox + status column per row type', () {
    const style = TextStyle(fontSize: 12);
    final file = GitChangesVisibleRow.file(change: change('aaaaa'), depth: 0);
    final folder = GitChangesVisibleRow.folder(
      folderPath: 'aaaaa',
      name: 'aaaaa',
      depth: 0,
      subtreeSelectedCount: 0,
      subtreeTotalCount: 1,
    );
    final wFile = gitChangesMinContentWidth(
      rows: [file],
      fileLabelStyle: style,
      folderLabelStyle: style,
    );
    final wFolder = gitChangesMinContentWidth(
      rows: [folder],
      fileLabelStyle: style,
      folderLabelStyle: style,
    );
    expect(wFile - wFolder, closeTo(kGitChangesTrailingColumnWidth, 1));
    expect(wFile, greaterThan(100));
  });

  test('files within a folder are ordered by basename', () {
    final sections = visibleGitChangesSections(
      staged: [change('b.java', staged: true)],
      unstaged: [change('a.dart'), change('c.txt')],
      expandedFolderPaths: const {},
    );
    final files = sections.changes.rows
        .where((r) => !r.isFolder)
        .map((r) => p.basename(r.change!.path))
        .toList();
    expect(files, ['a.dart', 'c.txt']);
  });
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_changes_visible_rows_test.dart`
Expected: FAIL — `GitChangesSection.staged` / `stagedTreeView` / new parameters are undefined.

- [ ] **Step 3: Implement the three-section projection**

Replace lines 219–300 of `client/lib/services/git/git_changes_visible_rows.dart` with:

```dart
/// Which change group a source-control section shows.
enum GitChangesSection { staged, changes, unversioned }

/// The three source-control sections.
class GitChangesSections extends Equatable {
  const GitChangesSections({
    required this.staged,
    required this.changes,
    required this.unversioned,
  });

  final GitChangesTreeViewData staged;
  final GitChangesTreeViewData changes;
  final GitChangesTreeViewData unversioned;

  @override
  List<Object?> get props => [staged, changes, unversioned];
}

/// Builds the three source-control sections from a status snapshot.
///
/// No cross-section merge: a partially staged path legitimately appears in
/// both `staged` and `changes`, and each row keeps its own index flag.
GitChangesSections visibleGitChangesSections({
  required List<GitFileChange> staged,
  required List<GitFileChange> unstaged,
  required Set<String> expandedFolderPaths,
}) {
  final changes = <GitFileChange>[];
  final unversioned = <GitFileChange>[];
  for (final c in unstaged) {
    (c.kind == GitChangeKind.untracked ? unversioned : changes).add(c);
  }
  return GitChangesSections(
    staged: visibleGitChangesTreeView(
      changes: staged,
      expandedFolderPaths: expandedFolderPaths,
    ),
    changes: visibleGitChangesTreeView(
      changes: changes,
      expandedFolderPaths: expandedFolderPaths,
    ),
    unversioned: visibleGitChangesTreeView(
      changes: unversioned,
      expandedFolderPaths: expandedFolderPaths,
    ),
  );
}

/// One section's tree. Checkbox state comes from [GitFileChange.staged], i.e.
/// the real index, not from a UI selection set.
GitChangesTreeViewData visibleGitChangesTreeView({
  required List<GitFileChange> changes,
  required Set<String> expandedFolderPaths,
}) {
  var selectedCount = 0;
  for (final c in changes) {
    if (c.staged) selectedCount++;
  }
  return GitChangesTreeViewData(
    rows: visibleGitChangesRows(
      changes: changes,
      expandedFolderPaths: expandedFolderPaths,
    ),
    selectedCount: selectedCount,
    totalCount: changes.length,
  );
}
```

Delete `mergeGitChangesByPath` entirely.

- [ ] **Step 4: Migrate `GitState` to the index model**

In `client/lib/cubits/git_cubit.dart`:

1. Constructor: replace `this.selectedPaths = const {}` with

```dart
    this.stagedTreeView = const GitChangesTreeViewData(
      rows: [],
      selectedCount: 0,
      totalCount: 0,
    ),
```

and add the field plus getter after `expandedFolderPaths`:

```dart
  /// Flattened rows for the staged section (index vs HEAD).
  final GitChangesTreeViewData stagedTreeView;
```

2. Delete the `selectedPaths` field and its doc comment.

3. `copyWith`: replace the `selectedPaths` parameter with

```dart
    GitChangesTreeViewData? stagedTreeView,
```

and the body line with

```dart
      stagedTreeView: stagedTreeView ?? this.stagedTreeView,
```

4. `props`: replace `selectedPaths,` with `stagedTreeView,`.

5. `_publish`:

```dart
      final sections = visibleGitChangesSections(
        staged: next.status.staged,
        unstaged: next.status.unstaged,
        expandedFolderPaths: next.expandedFolderPaths,
      );
      published = next.copyWith(
        stagedTreeView: sections.staged,
        changesTreeView: sections.changes,
        unversionedTreeView: sections.unversioned,
      );
```

6. `setRepoRoot`: delete `_knownChangedPaths = {};`, `selectedPaths: const {},`, and add

```dart
        stagedTreeView: const GitChangesTreeViewData(
          rows: [],
          selectedCount: 0,
          totalCount: 0,
        ),
```

7. `_runRefresh`: delete `_knownChangedPaths`, `_reconcileSelectedPaths`, and every `selectedPaths` reference. Replace

```dart
      final selected = _reconcileSelectedPaths(status);
      final next = state.copyWith(
        gitAvailable: true,
        isLoading: false,
        status: status,
        expandedFolderPaths: expanded,
        selectedPaths: selected,
      );
      if (next.status == state.status &&
          next.expandedFolderPaths == state.expandedFolderPaths &&
          next.selectedPaths == state.selectedPaths &&
          next.isLoading == state.isLoading &&
          next.gitAvailable == state.gitAvailable &&
          next.errorMessage == state.errorMessage) {
```

with

```dart
      final next = state.copyWith(
        gitAvailable: true,
        isLoading: false,
        status: status,
        expandedFolderPaths: expanded,
      );
      if (next.status == state.status &&
          next.expandedFolderPaths == state.expandedFolderPaths &&
          next.isLoading == state.isLoading &&
          next.gitAvailable == state.gitAvailable &&
          next.errorMessage == state.errorMessage) {
```

Delete the whole `_reconcileSelectedPaths` method.

8. Replace the six selection-model methods (`selectPath`, `deselectPath`, `selectFolder`, `deselectFolder`, `selectAll`, `selectNone`) and the helpers `_sectionPaths` / `_changedPathsUnder` with:

```dart
  // The staged section is the source of truth for checkboxes now. These entry
  // points stay as no-ops so the tree list keeps compiling until Task 9
  // rewires its callbacks to the stage/unstage operations.
  Future<void> selectPath(String path) async {}

  Future<void> deselectPath(String path) async {}

  Future<void> selectFolder(
    String folderPath,
    GitChangesSection section,
  ) async {}

  Future<void> deselectFolder(
    String folderPath,
    GitChangesSection section,
  ) async {}

  Future<void> selectAll(GitChangesSection section) async {}

  Future<void> selectNone(GitChangesSection section) async {}
```

9. `discardFolder`: replace the `mergeGitChangesByPath` argument with the unstaged list filtered by folder:

```dart
  Future<void> discardFolder(String folderPath) => _mutate(
    GitOperation.discard,
    () => _service.discardFolder(
      state.repoRoot,
      folderPath,
      changes: [
        for (final c in state.status.unstaged)
          if (c.path == folderPath || c.path.startsWith('$folderPath/')) c,
      ],
    ),
  );
```

10. `commit` and `generateCommitMessage`: source paths from the index until Task 7 removes the old service calls.

```dart
  List<String> get _stagedPaths => [
    for (final c in state.status.staged) c.path,
  ];
```

In `commit`, replace `state.selectedPaths.toList()` with `_stagedPaths` (both amend and normal branches), and the normal-branch guard with:

```dart
    if (_stagedPaths.isEmpty) return false;
```

In `generateCommitMessage`, replace the guard and diff call:

```dart
    if (dir.isEmpty ||
        _stagedPaths.isEmpty ||
        state.generatingCommitMessage) {
      return;
    }
```

```dart
      final diff = await _service.diffSelectedPaths(
        dir,
        _stagedPaths,
        untrackedPaths: const {},
      );
```

- [ ] **Step 5: Fix the panel's two staged gates**

In `client/lib/widgets/git/git_source_control_panel.dart`, replace both `state.selectedPaths.isNotEmpty` occurrences (generate button ~line 1052, commit button ~line 1186) with:

```dart
              state.status.staged.isNotEmpty,
```

- [ ] **Step 6: Update the cubit tests**

In `client/test/cubits/git_cubit_test.dart`:

1. Delete these tests entirely (they assert the removed selection model):
   - `changesTreeView is precomputed after status load`
   - `selectFolder selects every changed path under the folder`
   - `deselectFolder clears every selected path under the folder`
   - `selectAll on a section only selects that section`
   - `selectFolder is scoped to its section`
   - `untracked files are not auto-checked on first load`

2. Change `commit is a no-op when nothing is selected` to:

```dart
  test('commit is a no-op when the index has no staged paths', () async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _FakeGitService(statusToReturn: _repoWith()),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('feat: x');
    expect(await cubit.commit(), isFalse);
    expect(cubit.state.status.staged, isEmpty);
  });
```

3. Change `commit passes the selected paths to commitSelected` to:

```dart
  test('commit passes the staged index paths to commitSelected', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('feat: x');
    expect(await cubit.commit(), isTrue);
    expect(service.commitSelectedCalls, [
      ['add', '--', 'a.txt'],
      ['commit', '-m', 'feat: x', '--', 'a.txt'],
    ]);
  });
```

4. In `amend with selection stages and amends those paths`, keep the body but expect `service.commitAmendCalls` to be `[['feat: x', 'a.txt']]` (staged paths, not a selection set).

5. Add:

```dart
  test('publishes staged, changes and unversioned tree views', () async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _FakeGitService(
        statusToReturn: _repoWith(
          staged: [_staged],
          unstaged: [
            _unstaged,
            const GitFileChange(
              path: 'new.cpp',
              kind: GitChangeKind.untracked,
              staged: false,
            ),
          ],
        ),
      ),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(cubit.state.stagedTreeView.totalCount, 1);
    expect(cubit.state.stagedTreeView.allSelected, isTrue);
    expect(cubit.state.changesTreeView.totalCount, 1);
    expect(cubit.state.unversionedTreeView.totalCount, 1);
  });
```

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/services/git/git_changes_visible_rows_test.dart test/cubits/git_cubit_test.dart`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/services/git/git_changes_visible_rows.dart client/lib/cubits/git_cubit.dart client/lib/widgets/git/git_source_control_panel.dart client/test/services/git/git_changes_visible_rows_test.dart client/test/cubits/git_cubit_test.dart
git commit -m "feat(git): project staged/changes/unversioned from the real index"
```

---

### Task 7: Cubit stage/unstage/hunk operations and commit-from-index

**Files:**
- Modify: `client/lib/models/git_operation.dart`
- Modify: `client/lib/services/git/git_service.dart` (delete path-restricted commit APIs)
- Modify: `client/test/services/git/git_service_test.dart` (delete obsolete cases)
- Modify: `client/lib/cubits/git_cubit.dart`
- Modify: `client/test/cubits/git_cubit_test.dart`
- Modify: `client/test/cubits/git_cubit_generate_commit_test.dart`

**Interfaces:**
- Consumes: Task 1/2/3 service primitives and Task 4 `applyRightToLeft`.
- Produces:
  ```dart
  // GitCubit
  GitCubit({..., Filesystem? filesystem});
  Future<bool> stageFile(GitFileChange change);
  Future<bool> unstageFile(GitFileChange change);
  Future<bool> stageFolder(String folderPath, GitChangesSection section);
  Future<bool> unstageFolder(String folderPath, GitChangesSection section);
  Future<bool> stageSection(GitChangesSection section);
  Future<bool> unstageSection(GitChangesSection section);
  Future<bool> stageAll();
  Future<bool> unstageAll();
  Future<bool> stageHunk(String relativePath, DiffResult result, DiffBlock block);
  Future<bool> unstageHunk(String relativePath, DiffResult result, DiffBlock block);
  Future<String?> diffStagedPath(String relativePath, {bool ignoreWhitespace = false, bool fullContext = false});
  Future<String?> diffUnstagedPath(String relativePath, {bool ignoreWhitespace = false, bool fullContext = false, bool untracked = false});
  // GitOperation
  enum GitOperation { refresh, fetch, pull, push, commit, discard, init, checkout, branchCreate, stage, unstage }
  ```
- `GitService.commitAmend(String dir, String message)` loses its `paths` parameter; `commitSelected` and `diffSelectedPaths` are deleted.

- [ ] **Step 1: Write the failing cubit tests**

Append to `client/test/cubits/git_cubit_test.dart` and extend the fake (add `import '../../support/in_memory_filesystem.dart';` to the test imports):

```dart
  // inside _FakeGitService
  final List<List<String>> stagePathsCalls = [];
  final List<List<String>> unstagePathsCalls = [];
  final List<bool> unstageHasCommits = [];
  final List<List<String>> stageBlobCalls = [];
  final List<String> stageBlobTexts = [];
  final List<String> diffStagedPathsCalls = [];
  final List<List<String>> discardPathCalls = [];
  String indexTextToReturn = '';
  bool hasHeadToReturn = true;

  @override
  Future<void> stagePaths(String dir, List<String> paths) async {
    stagePathsCalls.add([...paths]);
  }

  @override
  Future<void> unstagePaths(
    String dir,
    List<String> paths, {
    bool hasCommits = true,
  }) async {
    unstagePathsCalls.add([...paths]);
    unstageHasCommits.add(hasCommits);
  }

  @override
  Future<void> stageBlob(
    String dir,
    String relativePath,
    String text, {
    bool fileMissing = false,
    bool removeIndexEntryWhenEmpty = false,
  }) async {
    stageBlobCalls.add([relativePath, '$fileMissing', '$removeIndexEntryWhenEmpty']);
    stageBlobTexts.add(text);
  }

  @override
  Future<String> readIndexText(String dir, String relativePath) async =>
      indexTextToReturn;

  @override
  Future<bool> hasHeadEntry(String dir, String relativePath) async =>
      hasHeadToReturn;

  @override
  Future<String> diffStagedPaths(String dir, List<String> paths) async {
    diffStagedPathsCalls.add([...paths]);
    return 'staged-diff';
  }

  @override
  Future<void> discardPath(
    String dir,
    String relativePath, {
    required bool untracked,
  }) async {
    discardPathCalls.add([relativePath, '$untracked']);
  }
```

Replace the fake's `commitSelected`/`commitAmend` overrides (delete `commitSelectedCalls` and make `commitAmend` two-arg):

```dart
  final List<String> commitMessages = [];
  final List<String> amendMessages = [];

  @override
  Future<void> commit(String dir, String message) async {
    commitMessages.add(message);
    await _record('commit');
  }

  @override
  Future<void> commitAmend(String dir, String message) async {
    amendMessages.add(message);
    await _record('commitAmend');
  }
```

Add these tests:

```dart
  test('stageFile stages the path in the index', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(unstaged: [_unstaged]));
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    expect(await cubit.stageFile(_unstaged), isTrue);
    expect(service.stagePathsCalls, [['b.txt']]);
  });

  test('unstageFile removes the index entry on an unborn branch', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(staged: [_staged]),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await cubit.unstageFile(_staged);
    expect(service.unstagePathsCalls, [['a.txt']]);
    expect(service.unstageHasCommits, [false]);
  });

  test('stageHunk writes the worktree hunk into the index blob', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(unstaged: [_unstaged]))
      ..indexTextToReturn = 'left\n';
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: [
        const DiffRow(
          kind: DiffRowKind.delete,
          leftText: 'left',
          leftLineNo: 1,
        ),
        const DiffRow(
          kind: DiffRowKind.insert,
          rightText: 'right',
          rightLineNo: 1,
        ),
      ],
      blocks: const [DiffBlock(startRow: 0, endRow: 2, kind: DiffRowKind.modify)],
    );
    expect(
      await cubit.stageHunk('b.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'right\n');
    // The default LocalFilesystem cannot see the fake '/repo' path, so the
    // worktree probe reports missing; the blob text still carries the hunk.
    expect(service.stageBlobCalls.single, ['b.txt', 'true', 'false']);
  });

  test('stageHunk keeps the worktree trailing newline for a new file', () async {
    final fs = InMemoryFilesystem();
    await fs.writeString('/repo/new.txt', 'x\n');
    final service = _FakeGitService(
      statusToReturn: _repoWith(unstaged: [_unstaged]),
    )..indexTextToReturn = '';
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: service,
      filesystem: fs,
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: const [
        DiffRow(kind: DiffRowKind.insert, rightText: 'x', rightLineNo: 1),
      ],
      blocks: const [
        DiffBlock(startRow: 0, endRow: 1, kind: DiffRowKind.insert),
      ],
    );
    expect(
      await cubit.stageHunk('new.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'x\n');
    expect(service.stageBlobCalls.single, ['new.txt', 'false', 'false']);
  });

  test('unstageHunk restores the HEAD side of the hunk into the index', () async {
    final service = _FakeGitService(statusToReturn: _repoWith(staged: [_staged]))
      ..indexTextToReturn = 'right\n'
      ..hasHeadToReturn = false;
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    final result = DiffResult(
      rows: [
        const DiffRow(kind: DiffRowKind.delete, leftText: 'left', leftLineNo: 1),
        const DiffRow(kind: DiffRowKind.insert, rightText: 'right', rightLineNo: 1),
      ],
      blocks: const [DiffBlock(startRow: 0, endRow: 2, kind: DiffRowKind.modify)],
    );
    expect(
      await cubit.unstageHunk('a.txt', result, result.blocks.single),
      isTrue,
    );
    expect(service.stageBlobTexts.single, 'left\n');
    expect(service.stageBlobCalls.single, ['a.txt', 'false', 'true']);
  });

  test('commit uses the index in normal and amend modes', () async {
    final service = _FakeGitService(
      statusToReturn: GitRepoStatus(
        isRepository: true,
        branch: 'main',
        hasCommits: true,
        staged: [_staged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    cubit.setCommitMessage('feat: index');
    expect(await cubit.commit(), isTrue);
    expect(service.commitMessages, ['feat: index']);
    cubit.setAmend(true);
    cubit.setCommitMessage('feat: amended');
    expect(await cubit.commit(), isTrue);
    expect(service.amendMessages, ['feat: amended']);
  });

  test('generateCommitMessage describes the staged index only', () async {
    final service = _FakeGitService(
      statusToReturn: _repoWith(
        staged: [_staged],
        unstaged: [_unstaged],
      ),
    );
    final cubit = GitCubit(registry: AgentCatalog.instance, service: service);
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await cubit.generateCommitMessage(AiFeatureSetting.commitMessage);
    expect(service.diffStagedPathsCalls.single, ['a.txt']);
  });
```

Delete the old `commitSelectedCalls` expectations in the remaining amend tests and `commit passes ...` test from Task 6 (it is replaced here by `commit uses the index...`).

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd client && dart run tool/run_tests.dart test/cubits/git_cubit_test.dart`
Expected: FAIL — stage/unstage methods are undefined, `commitAmend` arity mismatch.

- [ ] **Step 3: Implement the cubit operations**

In `client/lib/models/git_operation.dart`, append to the enum:

```dart
  stage,
  unstage,
```

In `client/lib/cubits/git_cubit.dart`:

1. Add imports:

```dart
import 'package:path/path.dart' as p;

import '../services/diff/diff_hunk_applier.dart';
import '../services/diff/diff_model.dart';
import '../services/io/filesystem.dart';
```

2. Constructor: add `Filesystem? filesystem,` and initialize `_fs = filesystem ?? LocalFilesystem()`. Declare:

```dart
  final Filesystem _fs;
```

3. Add the operations after `discardFolder`:

```dart
  /// Paths shown by [section] in the current status snapshot.
  List<String> _pathsIn(GitChangesSection section) => switch (section) {
    GitChangesSection.staged => [
      for (final c in state.status.staged) c.path,
    ],
    GitChangesSection.changes => [
      for (final c in state.status.unstaged)
        if (c.kind != GitChangeKind.untracked) c.path,
    ],
    GitChangesSection.unversioned => [
      for (final c in state.status.unstaged)
        if (c.kind == GitChangeKind.untracked) c.path,
    ],
  };

  List<String> _pathsUnder(String folderPath, GitChangesSection section) => [
    for (final path in _pathsIn(section))
      if (path == folderPath || path.startsWith('$folderPath/')) path,
  ];

  Future<bool> stageFile(GitFileChange change) => _mutate(
    GitOperation.stage,
    () => _service.stagePaths(state.repoRoot, [change.path]),
  );

  Future<bool> unstageFile(GitFileChange change) => _mutate(
    GitOperation.unstage,
    () => _service.unstagePaths(
      state.repoRoot,
      [change.path],
      hasCommits: state.status.hasCommits,
    ),
  );

  Future<bool> stageFolder(String folderPath, GitChangesSection section) =>
      _mutate(
        GitOperation.stage,
        () => _service.stagePaths(
          state.repoRoot,
          _pathsUnder(folderPath, section),
        ),
      );

  Future<bool> unstageFolder(String folderPath, GitChangesSection section) =>
      _mutate(
        GitOperation.unstage,
        () => _service.unstagePaths(
          state.repoRoot,
          _pathsUnder(folderPath, section),
          hasCommits: state.status.hasCommits,
        ),
      );

  Future<bool> stageSection(GitChangesSection section) => _mutate(
    GitOperation.stage,
    () => _service.stagePaths(state.repoRoot, _pathsIn(section)),
  );

  Future<bool> unstageSection(GitChangesSection section) => _mutate(
    GitOperation.unstage,
    () => _service.unstagePaths(
      state.repoRoot,
      _pathsIn(section),
      hasCommits: state.status.hasCommits,
    ),
  );

  Future<bool> stageAll() => _mutate(
    GitOperation.stage,
    () => _service.stagePaths(state.repoRoot, [
      for (final c in state.status.unstaged) c.path,
    ]),
  );

  Future<bool> unstageAll() => _mutate(
    GitOperation.unstage,
    () => _service.unstagePaths(
      state.repoRoot,
      [for (final c in state.status.staged) c.path],
      hasCommits: state.status.hasCommits,
    ),
  );

  /// Stages one hunk of an unstaged diff: the index becomes the left file with
  /// this block taken from the working-tree side.
  Future<bool> stageHunk(
    String relativePath,
    DiffResult result,
    DiffBlock block,
  ) {
    final dir = state.repoRoot;
    return _mutate(GitOperation.stage, () async {
      final indexText = await _service.readIndexText(dir, relativePath);
      final absolute = _fs.pathContext.joinAll([
        dir,
        ...relativePath.split('/'),
      ]);
      final exists = (await _fs.stat(absolute)).exists;
      final worktreeText = exists ? await _fs.readString(absolute) : null;
      // When the block reaches the end of the file, the worktree owns the
      // final newline (new files, trailing-newline edits); otherwise keep the
      // index side's newline policy.
      final reachesEof = result.rows
          .skip(block.endRow)
          .every((row) => !row.hasRight);
      final next = DiffHunkApplier.applyRightToLeft(
        result: result,
        block: block,
        leftFileText: indexText,
        preferTrailingNewline: reachesEof && worktreeText != null
            ? worktreeText.endsWith('\n')
            : null,
      );
      await _service.stageBlob(
        dir,
        relativePath,
        next,
        fileMissing: !exists,
      );
    });
  }

  /// Unstages one hunk of a staged diff: the index takes the HEAD side of the
  /// block back. On an unborn HEAD, an emptied new file loses its entry.
  Future<bool> unstageHunk(
    String relativePath,
    DiffResult result,
    DiffBlock block,
  ) {
    final dir = state.repoRoot;
    return _mutate(GitOperation.unstage, () async {
      final indexText = await _service.readIndexText(dir, relativePath);
      final next = DiffHunkApplier.applyLeftToRight(
        result: result,
        block: block,
        rightFileText: indexText,
      );
      final hasHead = await _service.hasHeadEntry(dir, relativePath);
      await _service.stageBlob(
        dir,
        relativePath,
        next,
        removeIndexEntryWhenEmpty: !hasHead,
      );
    });
  }

  Future<String?> diffStagedPath(
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
  }) async {
    try {
      return await _service.diffStaged(
        state.repoRoot,
        relativePath,
        ignoreWhitespace: ignoreWhitespace,
        fullContext: fullContext,
      );
    } on GitException catch (e) {
      _publish(state.copyWith(errorMessage: e.message), recomputeRows: false);
      return null;
    }
  }

  Future<String?> diffUnstagedPath(
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) async {
    try {
      return await _service.diffUnstaged(
        state.repoRoot,
        relativePath,
        ignoreWhitespace: ignoreWhitespace,
        fullContext: fullContext,
        untracked: untracked,
      );
    } on GitException catch (e) {
      _publish(state.copyWith(errorMessage: e.message), recomputeRows: false);
      return null;
    }
  }
```

4. Replace `discard` with an index-aware implementation (keep the name):

```dart
  Future<void> discard(GitFileChange change) => _mutate(
    GitOperation.discard,
    () => _service.discardPath(
      state.repoRoot,
      change.path,
      untracked: change.kind == GitChangeKind.untracked,
    ),
  );
```

5. `commit`:

```dart
  Future<bool> commit() async {
    final message = state.commitMessage.trim();
    if (message.isEmpty) return false;
    if (state.amend) {
      if (!state.status.hasCommits) return false;
      final ok = await _mutate(
        GitOperation.commit,
        () => _service.commitAmend(state.repoRoot, message),
      );
      if (ok) {
        _publish(state.copyWith(commitMessage: ''), recomputeRows: false);
      }
      return ok;
    }
    if (state.status.staged.isEmpty) return false;
    final ok = await _mutate(
      GitOperation.commit,
      () => _service.commit(state.repoRoot, message),
    );
    if (ok) {
      _publish(state.copyWith(commitMessage: ''), recomputeRows: false);
    }
    return ok;
  }
```

6. `generateCommitMessage`: replace the guard and diff call:

```dart
    if (dir.isEmpty ||
        state.status.staged.isEmpty ||
        state.generatingCommitMessage) {
      return;
    }
```

```dart
      final diff = await _service.diffStagedPaths(
        dir,
        [for (final c in state.status.staged) c.path],
      );
```

Delete the now-unused `_stagedPaths` getter from Task 6.

- [ ] **Step 4: Remove the path-restricted service APIs**

In `client/lib/services/git/git_service.dart`:

1. Delete `commitSelected`.
2. Change `commitAmend` to:

```dart
  /// Amends HEAD using the current index. The message is rewritten; staged
  /// content and the commit tree come from the index.
  Future<void> commitAmend(String dir, String message) =>
      _run(dir, ['commit', '--amend', '-m', message]);
```

3. Delete `diffSelectedPaths`.

In `client/test/services/git/git_service_test.dart`, delete the tests that call `commitSelected`, `commitAmend` with three arguments, and `diffSelectedPaths` (search for those names).

- [ ] **Step 5: Update the generate-commit test**

In `client/test/cubits/git_cubit_generate_commit_test.dart`, replace `diffSelectedPathsCalls` with a `diffStagedPathsCalls` recorder (same pattern as the fake above) and assert the staged path list, not `selectedPaths`.

- [ ] **Step 6: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/cubits/git_cubit_test.dart test/cubits/git_cubit_generate_commit_test.dart test/services/git/git_service_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/models/git_operation.dart client/lib/cubits/git_cubit.dart client/lib/services/git/git_service.dart client/test/cubits/git_cubit_test.dart client/test/cubits/git_cubit_generate_commit_test.dart client/test/services/git/git_service_test.dart
git commit -m "feat(git): stage, unstage and revert hunks through the real index"
```

---

### Task 8: l10n keys for the staging UI

**Files:**
- Modify: `client/lib/i18n/git_en.i18n.json`
- Modify: `client/lib/i18n/git_zh.i18n.json`
- Generated: `client/lib/l10n/*` via the l10n tool

**Interfaces:**
- Produces (accessed as `context.l10n.git.<key>`):
  `stage`, `unstage`, `stageFile`, `unstageFile`, `stageHunk`, `unstageHunk`, `revertHunk`, `stageFolder`, `unstageFolder`, `stageAll`, `unstageAll`, `stageFailed`, `unstageFailed`, `discardFailed`, `confirmDiscardFileTitle`, `confirmDiscardFileBody(path)`.

- [ ] **Step 1: Add the keys**

Append to `client/lib/i18n/git_en.i18n.json`:

```json
"stage": "Stage",
"unstage": "Unstage",
"stageFile": "Stage file",
"unstageFile": "Unstage file",
"stageHunk": "Stage hunk",
"unstageHunk": "Unstage hunk",
"revertHunk": "Revert hunk",
"stageFolder": "Stage folder",
"unstageFolder": "Unstage folder",
"stageAll": "Stage all",
"unstageAll": "Unstage all",
"stageFailed": "Failed to stage changes: {error}",
"unstageFailed": "Failed to unstage changes: {error}",
"discardFailed": "Failed to discard changes: {error}",
"confirmDiscardFileTitle": "Discard file changes?",
"confirmDiscardFileBody": "Discard all unstaged changes in {path}? This cannot be undone."
```

Append to `client/lib/i18n/git_zh.i18n.json`:

```json
"stage": "暂存",
"unstage": "取消暂存",
"stageFile": "暂存文件",
"unstageFile": "取消暂存文件",
"stageHunk": "暂存此块",
"unstageHunk": "取消暂存此块",
"revertHunk": "还原此块",
"stageFolder": "暂存文件夹",
"unstageFolder": "取消暂存文件夹",
"stageAll": "全部暂存",
"unstageAll": "全部取消暂存",
"stageFailed": "暂存失败：{error}",
"unstageFailed": "取消暂存失败：{error}",
"discardFailed": "还原失败：{error}",
"confirmDiscardFileTitle": "还原文件修改？",
"confirmDiscardFileBody": "将丢弃 {path} 中所有未暂存的修改，且无法撤销。"
```

- [ ] **Step 2: Regenerate**

Run: `cd client && dart run tool/generate_l10n.dart`
Expected: exits 0 and updates `client/lib/l10n/`.

- [ ] **Step 3: Verify**

Run: `cd client && flutter analyze lib/i18n lib/l10n`
Expected: No issues found.

- [ ] **Step 4: Commit**

```bash
git add client/lib/i18n/git_en.i18n.json client/lib/i18n/git_zh.i18n.json client/lib/l10n
git commit -m "feat(i18n): add staging and hunk action strings"
```

---

### Task 9: Source-control panel renders three sections

**Files:**
- Modify: `client/lib/widgets/git/git_changes_tree_list.dart`
- Modify: `client/lib/widgets/git/git_change_tile.dart`
- Modify: `client/lib/widgets/git/git_change_folder_tile.dart`
- Modify: `client/lib/widgets/git/git_context_menu.dart`
- Modify: `client/lib/widgets/git/git_source_control_panel.dart`
- Modify: `client/test/widgets/git/git_changes_tree_list_test.dart`
- Modify: `client/test/widgets/git/git_source_control_panel_selection_test.dart` (delete selection-model cases)

**Interfaces:**
- Consumes: Task 6's `stagedTreeView` + `GitChangesSection.staged`, Task 7's stage/unstage ops, Task 8's strings.
- Produces:
  ```dart
  typedef GitChangeSelection = ({GitFileChange change, GitChangesSection section});

  GitChangesTreeList({
    required GitChangesTreeViewData stagedTreeView,
    required GitChangesTreeViewData changesTreeView,
    required GitChangesTreeViewData unversionedTreeView,
    ...
    GitChangeSelection? selected,
    ValueChanged<GitChangeSelection>? onSelect,
    required ValueChanged<GitFileChange> onOpenDiff,
    required ValueChanged<GitFileChange> onConfirmDiscard, // only section != staged
    ...
  })
  ```
- `GitChangeTile.onDiscard` and `GitChangeFolderTile.onDiscardFolder` become nullable; the row hides discard when null. `GitFileContextMenu`/`GitFolderContextMenu` take nullable `onDiscard`/`onDiscardFolder` and include the item only when non-null.

- [ ] **Step 1: Update the tree-list test harness**

In `client/test/widgets/git/git_changes_tree_list_test.dart`:

1. `buildTreeList` passes `stagedTreeView: cubit.state.stagedTreeView`, `selected: null`, `onSelect: (_) {}`.
2. Delete the section-toggle tests that assert `selectedPaths`:
   - the test ending with `expect(cubit.state.selectedPaths, isEmpty);`
   - the test ending with `expect(cubit.state.selectedPaths, {'a.java', 'b.dart', 'new.cpp'});`
3. Add:

```dart
  testWidgets('renders staged, changes and unversioned sections', (
    tester,
  ) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    expect(find.byKey(const ValueKey('staged:file:a.java')), findsOneWidget);
    expect(find.byKey(const ValueKey('changes:file:b.dart')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('unversioned:file:new.cpp')),
      findsOneWidget,
    );
    expect(find.text('a.java'), findsOneWidget);
    expect(find.text('b.dart'), findsOneWidget);
    expect(find.text('new.cpp'), findsOneWidget);
  });

  testWidgets('staged rows render a checked index checkbox', (tester) async {
    final cubit = GitCubit(
      registry: AgentCatalog.instance,
      service: _TreeStub(),
    );
    addTearDown(cubit.close);
    await cubit.setRepoRoot('/repo');
    await tester.pumpWidget(buildTreeList(cubit: cubit));
    await tester.pump();

    final checkbox = find.descendant(
      of: find.byKey(const ValueKey('staged:file:a.java')),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);

    final changesBox = find.descendant(
      of: find.byKey(const ValueKey('changes:file:b.dart')),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(changesBox).value, isFalse);
  });
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_changes_tree_list_test.dart`
Expected: FAIL — `stagedTreeView` is undefined.

- [ ] **Step 3: Implement the three-section list**

In `client/lib/widgets/git/git_changes_tree_list.dart`:

1. Add the typedef above the widget:

```dart
typedef GitChangeSelection = ({
  GitFileChange change,
  GitChangesSection section,
});
```

2. Constructor: add `required this.stagedTreeView,`, replace `selectedPath` with `this.selected`, and replace `onSelect` with `ValueChanged<GitChangeSelection>? onSelect = _noopSelect` where `_noopSelect` is:

```dart
void _noopSelect(GitChangeSelection _) {}
```

Fields:

```dart
  final GitChangesTreeViewData stagedTreeView;
  final GitChangeSelection? selected;
  final ValueChanged<GitChangeSelection>? onSelect;
```

3. `build`: include all three views in the min-width max and slivers. Pass `GitChangesSection.staged` first, then `changes`, then `unversioned`.

4. `_sectionSlivers` header:

```dart
          title: switch (section) {
            GitChangesSection.staged => context.l10n.git.stagedChanges,
            GitChangesSection.changes => context.l10n.git.changes,
            GitChangesSection.unversioned => context.l10n.git.unversionedFiles,
          },
          allSelected: view.allSelected,
          noneSelected: view.noneSelected,
          onToggleAll: () {
            if (section == GitChangesSection.staged) {
              unawaited(widget.cubit.unstageSection(section));
            } else {
              unawaited(widget.cubit.stageSection(section));
            }
          },
```

5. `_buildTile` key prefix:

```dart
    final keyPrefix = switch (section) {
      GitChangesSection.staged => 'staged',
      GitChangesSection.changes => 'changes',
      GitChangesSection.unversioned => 'unversioned',
    };
```

6. Folder tile callbacks:

```dart
        onStage: () => unawaited(
          widget.cubit.stageFolder(row.folderPath!, section),
        ),
        onUnstage: () => unawaited(
          widget.cubit.unstageFolder(row.folderPath!, section),
        ),
        onDiscardFolder: section == GitChangesSection.staged
            ? null
            : () => unawaited(_confirmDiscardFolder(row.folderPath!)),
```

7. File tile callbacks:

```dart
      selected:
          widget.selected?.section == section &&
          widget.selected?.change.path == change.path,
      onSelect: () => widget.onSelect?.call((change: change, section: section)),
      onStage: () => unawaited(widget.cubit.stageFile(change)),
      onUnstage: () => unawaited(widget.cubit.unstageFile(change)),
      onDiscard: section == GitChangesSection.staged
          ? null
          : () => widget.onConfirmDiscard(change),
```

- [ ] **Step 4: Make discard optional in the tiles and menus**

1. `GitChangeTile`: `final VoidCallback? onDiscard;` and in the right-click handler, `discardEnabled: onDiscard != null`, `onDiscard: onDiscard ?? () {}`. Check how the tile calls `GitFileContextMenu.show` and pass `onDiscard: onDiscard`.

2. `GitChangeFolderTile`: `final VoidCallback? onDiscardFolder;`, pass `onDiscardFolder: onDiscardFolder` to `GitFolderContextMenu.show`.

3. `GitFileContextMenu.show`: change `required VoidCallback onDiscard` to `VoidCallback? onDiscard`; add `if (onDiscard != null)` around the discard `TpActionMenuSpec.item`; in the switch keep `case 'discard': onDiscard?.call();`.

4. `GitFolderContextMenu.show`: same change for `onDiscardFolder`.

5. Relabel the stage/unstage items in both menus:

```dart
        label: staged ? l10n.git.unstage : l10n.git.stage,
```

and for folders:

```dart
        label: l10n.git.stageFolder,
```
```dart
        label: l10n.git.unstageFolder,
```

- [ ] **Step 5: Migrate the panel**

In `client/lib/widgets/git/git_source_control_panel.dart`:

1. Replace `String? _selectedPath;` with:

```dart
  GitChangeSelection? _selection;
```

2. Add the resolver helpers at file scope:

```dart
String scmRelativePathFor(
  String absolutePath,
  String repoRoot,
  p.Context pathContext,
) {
  final normalized = pathContext.normalize(absolutePath);
  final root = pathContext.normalize(repoRoot);
  if (normalized == root) return '';
  if (!pathContext.isWithin(root, normalized)) return '';
  return p.posix.joinAll(
    pathContext.split(pathContext.relative(normalized, from: root)),
  );
}

({GitCubit git, RuntimeContext workContext, String targetId})?
resolveScmDiffContext(BuildContext context, String absolutePath) {
  final scope = WorkspaceToolsScope.maybeOf(context);
  if (scope == null) return null;
  WorkspaceTargetSlice? bestSlice;
  String? bestRoot;
  var bestLen = -1;
  for (final slice in scope.targetSlices) {
    final ctx = slice.tools.context.filesystem.pathContext;
    for (final root in slice.roots) {
      final normalized = ctx.normalize(absolutePath);
      final nRoot = ctx.normalize(root);
      if ((normalized == nRoot || ctx.isWithin(nRoot, normalized)) &&
          nRoot.length > bestLen) {
        bestSlice = slice;
        bestRoot = root;
        bestLen = nRoot.length;
      }
    }
  }
  if (bestSlice == null || bestRoot == null) return null;
  final workContext = bestSlice.tools.context;
  final git = context.read<GitRepoStore>().cubitFor(
    bestRoot,
    workContext: workContext,
  );
  return (git: git, workContext: workContext, targetId: bestSlice.targetId);
}
```

Add imports: `package:collection/collection.dart`, `package:path/path.dart as p` (new), `../../models/diff_identity.dart` (already), `../../services/storage/runtime_context.dart`, `../../services/workbench/workbench_editor_opener.dart` (already), `../../services/workspace/workspace_tools_scope.dart`.

3. Replace `_openDiff`:

```dart
  Future<void> _openDiff(GitFileChange change, GitChangesSection section) async {
    if (change.isSubmodule) {
      widget.onOpenSubmodule?.call(change.path);
      return;
    }
    final absolutePath = _absoluteChangePath(change);
    final resolved = resolveScmDiffContext(context, absolutePath);
    if (resolved == null) return;
    final git = resolved.git;
    final ctx = resolved.workContext.filesystem.pathContext;
    final relative = scmRelativePathFor(
      absolutePath,
      git.state.repoRoot,
      ctx,
    );
    if (relative.isEmpty) return;
    final mode = switch (section) {
      GitChangesSection.staged => ScmDiffMode.staged,
      GitChangesSection.changes => ScmDiffMode.unstaged,
      GitChangesSection.unversioned => ScmDiffMode.unversioned,
    };
    final load = (bool ignoreWhitespace, bool fullContext) => switch (mode) {
      ScmDiffMode.staged => git.diffStagedPath(
        relative,
        ignoreWhitespace: ignoreWhitespace,
        fullContext: fullContext,
      ),
      _ => git.diffUnstagedPath(
        relative,
        ignoreWhitespace: ignoreWhitespace,
        fullContext: fullContext,
        untracked: change.kind == GitChangeKind.untracked,
      ),
    };
    final diff = await load(false, false);
    if (!mounted || diff == null) return;
    context.read<WorkbenchEditorOpener>().openDiff(
      workspaceId: widget.workspaceId,
      identity: ScmDiffIdentity(
        absolutePath,
        mode,
        repoRoot: git.state.repoRoot,
        targetId: resolved.targetId,
      ),
      title: change.path,
      diffText: diff,
      reloadDiff: (ignoreWhitespace, fullContext) =>
          load(ignoreWhitespace, fullContext),
      onWorkingTreeWritten: () => git.refresh(),
    );
  }
```

4. Replace `_syncSelectedPath` and `_statusPathsEqual` with:

```dart
  void _syncSelection() {
    final selection = _selection;
    if (selection == null) return;
    final paths = switch (selection.section) {
      GitChangesSection.staged => _cubit.state.status.staged,
      GitChangesSection.changes => _cubit.state.status.unstaged
          .where((c) => c.kind != GitChangeKind.untracked)
          .toList(),
      GitChangesSection.unversioned => _cubit.state.status.unstaged
          .where((c) => c.kind == GitChangeKind.untracked)
          .toList(),
    };
    final stillThere = paths.any((c) => c.path == selection.change.path);
    if (!stillThere) setState(() => _selection = null);
  }
```

Call it wherever `_syncSelectedPath` was called (listener/body build).

5. `GitChangesTreeList` construction:

```dart
                    return GitChangesTreeList(
                      stagedTreeView: state.stagedTreeView,
                      changesTreeView: state.changesTreeView,
                      unversionedTreeView: state.unversionedTreeView,
                      cubit: _cubit,
                      listScrollController: _changesScrollController,
                      horizontalScrollEnabled: widget.horizontalScrollEnabled,
                      selected: _selection,
                      onSelect: (selection) {
                        setState(() => _selection = selection);
                        unawaited(
                          _openDiff(selection.change, selection.section),
                        );
                      },
                      onOpenDiff: (change) {
                        final section = _selection?.section ??
                            GitChangesSection.changes;
                        unawaited(_openDiff(change, section));
                      },
                      onConfirmDiscard: _confirmDiscard,
                      onOpenFile: _openFile,
                      treeIndentGuidesVisible: widget.treeIndentGuidesVisible,
                    );
```

6. Replace `_discardSelected`, `_findChange`, `_syncSelectedPath` and `_statusPathsEqual` (lines ~881–924) with:

```dart
  Future<void> _discardSelected(GitChangeSelection selection) async {
    if (selection.section == GitChangesSection.staged) return;
    await _confirmDiscard(selection.change);
  }
```

In the `BlocConsumer.listenWhen` (line ~935), replace `!_statusPathsEqual(prev.status, next.status)` with:

```dart
            !const SetEquality<String>()
                .equals(_changePaths(prev.status), _changePaths(next.status)),
```

using `package:collection`'s `SetEquality` (already a dependency; import it). Add the helper:

```dart
  Set<String> _changePaths(GitRepoStatus status) => {
    for (final c in status.staged) c.path,
    for (final c in status.unstaged) c.path,
  };
```

Replace the listener body's `_syncSelectedPath(state);` with `_syncSelection();`.

7. Header discard gate:

```dart
                onDiscardSelected: _selection == null
                    ? null
                    : () => unawaited(_discardSelected(_selection!)),
```

Delete the remaining `_selectedPath` references.

8. Delete the six no-op selection methods (`selectPath`, `deselectPath`, `selectFolder`, `deselectFolder`, `selectAll`, `selectNone`) from `GitCubit`; nothing calls them after this task.

- [ ] **Step 6: Update panel tests**

In `client/test/widgets/git/git_source_control_panel_selection_test.dart`, delete tests that click rows to toggle the commit checkbox or assert `cubit.state.selectedPaths`. Keep and update the open-diff tests to expect `ScmDiffMode.unstaged` for the Changes section; add one test asserting a staged row opens `ScmDiffMode.staged`.

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/widgets/git/git_changes_tree_list_test.dart test/widgets/git/git_source_control_panel_selection_test.dart test/widgets/git/git_source_control_panel_header_test.dart`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/widgets/git client/test/widgets/git
git commit -m "feat(scm): render staged, changes and unversioned sections"
```

---

### Task 10: `DiffGitActions`, toolbar file buttons and viewer plumbing

**Files:**
- Create: `client/lib/widgets/diff/diff_git_actions.dart`
- Modify: `client/lib/widgets/diff/diff_toolbar.dart`
- Modify: `client/lib/widgets/diff/diff_viewer.dart`
- Test: `client/test/widgets/diff/diff_toolbar_git_actions_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class DiffGitActions {
    const DiffGitActions({
      this.onStageFile,
      this.onUnstageFile,
      this.onDiscardFile,
      this.onStageHunk,
      this.onUnstageHunk,
      this.onRevertHunk,
      this.busy = false,
    });
    final Future<void> Function()? onStageFile;
    final Future<void> Function()? onUnstageFile;
    final Future<void> Function()? onDiscardFile;
    final Future<void> Function(DiffResult result, DiffBlock block)? onStageHunk;
    final Future<void> Function(DiffResult result, DiffBlock block)? onUnstageHunk;
    final Future<void> Function(DiffResult result, DiffBlock block)? onRevertHunk;
    final bool busy;
    bool get hasFileActions;
    bool get hasHunkActions;
  }
  ```
- `DiffViewer` and both `DiffViewer.fromTexts` / `fromUnifiedDiff` gain `DiffGitActions? gitActions` and `GestureTapDownCallback? onSecondaryTapDown`.

- [ ] **Step 1: Write the failing toolbar test**

Create `client/test/widgets/diff/diff_toolbar_git_actions_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/widgets/diff/diff_git_actions.dart';
import 'package:teampilot/widgets/diff/diff_toolbar.dart';
import 'package:teampilot/widgets/diff/diff_view_controller.dart';

void main() {
  Widget harness(DiffGitActions actions) => MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: DiffToolbar(
        controller: DiffViewController(),
        mode: DiffViewMode.unified,
        onModeChanged: (_) {},
        ignoreWhitespace: false,
        onIgnoreWhitespaceChanged: (_) {},
        showIgnoreWhitespace: false,
        fullContext: false,
        onFullContextChanged: (_) {},
        showFullContext: false,
        foldUnchanged: false,
        onFoldUnchangedChanged: (_) {},
        showFoldUnchanged: false,
        gitActions: actions,
      ),
    ),
  );

  testWidgets('unstaged actions show discard and stage, not unstage', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        DiffGitActions(
          onStageFile: () async {},
          onDiscardFile: () async {},
        ),
      ),
    );
    expect(find.byKey(const Key('diff-stage-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-discard-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-unstage-file')), findsNothing);
  });

  testWidgets('staged actions show unstage only', (tester) async {
    await tester.pumpWidget(
      harness(DiffGitActions(onUnstageFile: () async {})),
    );
    expect(find.byKey(const Key('diff-unstage-file')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-file')), findsNothing);
    expect(find.byKey(const Key('diff-discard-file')), findsNothing);
  });

  testWidgets('busy actions replace buttons with a spinner', (tester) async {
    await tester.pumpWidget(
      harness(
        DiffGitActions(onStageFile: () async {}, busy: true),
      ),
    );
    expect(find.byKey(const Key('diff-git-busy')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-file')), findsNothing);
  });
}
```

> The harness uses the default `WorkspacePageChrome.workspace`; no title, save, or File|Diff pill is needed.

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/diff/diff_toolbar_git_actions_test.dart`
Expected: FAIL — `DiffGitActions` is undefined.

- [ ] **Step 3: Create `DiffGitActions`**

Create `client/lib/widgets/diff/diff_git_actions.dart`:

```dart
import '../../services/diff/diff_model.dart';

/// Git operations available for the diff currently on screen.
///
/// A null callback means the action is not valid for this diff mode:
/// - unstaged/unversioned: stage file, discard file, stage hunk, revert hunk
/// - staged: unstage file, unstage hunk
/// - changes (HEAD diff): none
class DiffGitActions {
  const DiffGitActions({
    this.onStageFile,
    this.onUnstageFile,
    this.onDiscardFile,
    this.onStageHunk,
    this.onUnstageHunk,
    this.onRevertHunk,
    this.busy = false,
  });

  final Future<void> Function()? onStageFile;
  final Future<void> Function()? onUnstageFile;
  final Future<void> Function()? onDiscardFile;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onStageHunk;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onUnstageHunk;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onRevertHunk;

  /// True while a git mutation is in flight; toolbar shows a spinner and the
  /// hunk gutter disables itself.
  final bool busy;

  bool get hasFileActions =>
      onStageFile != null || onUnstageFile != null || onDiscardFile != null;

  bool get hasHunkActions =>
      onStageHunk != null || onUnstageHunk != null || onRevertHunk != null;
}
```

- [ ] **Step 4: Wire the toolbar**

In `client/lib/widgets/diff/diff_toolbar.dart`:

1. Constructor: add `this.gitActions = const DiffGitActions(),` and the field:

```dart
  final DiffGitActions gitActions;
```

2. Import `diff_git_actions.dart`.

3. Insert before the `FileDiffSurfaceToggle` block (after the change navigator):

```dart
          if (gitActions.hasFileActions) ...[
            const SizedBox(width: 4),
            if (gitActions.busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  key: Key('diff-git-busy'),
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else ...[
              if (gitActions.onDiscardFile != null)
                TpIconButton(
                  key: const Key('diff-discard-file'),
                  icon: Icons.undo,
                  tooltip: l10n.git.discard,
                  size: _actionSize,
                  compact: true,
                  color: iconColor,
                  onTap: () => unawaited(gitActions.onDiscardFile!()),
                ),
              if (gitActions.onUnstageFile != null)
                TpIconButton(
                  key: const Key('diff-unstage-file'),
                  icon: Icons.remove,
                  tooltip: l10n.git.unstageFile,
                  size: _actionSize,
                  compact: true,
                  color: iconColor,
                  onTap: () => unawaited(gitActions.onUnstageFile!()),
                ),
              if (gitActions.onStageFile != null)
                TpIconButton(
                  key: const Key('diff-stage-file'),
                  icon: Icons.add,
                  tooltip: l10n.git.stageFile,
                  size: _actionSize,
                  compact: true,
                  color: iconColor,
                  onTap: () => unawaited(gitActions.onStageFile!()),
                ),
            ],
          ],
```

Add `import 'dart:async';` if missing.

- [ ] **Step 5: Wire `DiffViewer`**

In `client/lib/widgets/diff/diff_viewer.dart`:

1. Add constructor params `this.gitActions = const DiffGitActions(),` and `this.onSecondaryTapDown,` to the main constructor and both factories; add fields:

```dart
  final DiffGitActions gitActions;
  final GestureTapDownCallback? onSecondaryTapDown;
```

2. Pass `gitActions: widget.gitActions` to `DiffToolbar`.

3. Wrap the body in a gesture detector:

```dart
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: widget.onSecondaryTapDown,
            child: _bodyReady
                ? _buildBody(context)
                : const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
          ),
        ),
```

- [ ] **Step 6: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/widgets/diff/diff_toolbar_git_actions_test.dart`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add client/lib/widgets/diff/diff_git_actions.dart client/lib/widgets/diff/diff_toolbar.dart client/lib/widgets/diff/diff_viewer.dart client/test/widgets/diff/diff_toolbar_git_actions_test.dart
git commit -m "feat(diff): add git action bundle and file-level toolbar buttons"
```

---

### Task 11: Hunk action gutter in side-by-side and unified views

**Files:**
- Create: `client/lib/widgets/diff/diff_hunk_action_gutter.dart`
- Delete: `client/lib/widgets/diff/diff_hunk_apply_gutter.dart`
- Modify: `client/lib/widgets/diff/side_by_side_diff_view.dart`
- Modify: `client/lib/widgets/diff/unified_diff_view.dart`
- Modify: `client/lib/widgets/diff/diff_viewer.dart`
- Test: `client/test/widgets/diff/diff_hunk_action_gutter_test.dart`

**Interfaces:**
- Consumes: `DiffBlock`, `DiffGitActions`.
- Produces:
  ```dart
  class DiffHunkActionGutter extends StatelessWidget {
    const DiffHunkActionGutter({
      required this.result,
      required this.blocks,
      required this.scrollOffset,
      required this.lineHeight,
      required this.topPadding,
      this.actions = const DiffGitActions(),
      super.key,
    });
    final DiffResult result;
  }
  ```
  Keys: `diff-stage-hunk-<startRow>`, `diff-unstage-hunk-<startRow>`, `diff-revert-hunk-<startRow>`.

- [ ] **Step 1: Write the failing widget test**

Create `client/test/widgets/diff/diff_hunk_action_gutter_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/l10n/l10n_compat.dart';
import 'package:teampilot/services/diff/diff_model.dart';
import 'package:teampilot/widgets/diff/diff_git_actions.dart';
import 'package:teampilot/widgets/diff/diff_hunk_action_gutter.dart';

void main() {
  const block = DiffBlock(
    startRow: 0,
    endRow: 2,
    kind: DiffRowKind.modify,
  );
  final result = DiffResult(rows: const [], blocks: const [block]);

  Widget wrap(DiffGitActions actions) => MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: Scaffold(
      body: DiffHunkActionGutter(
        result: result,
        blocks: const [block],
        scrollOffset: 0,
        lineHeight: 20,
        topPadding: 0,
        actions: actions,
      ),
    ),
  );

  testWidgets('unstaged shows stage and revert per hunk', (tester) async {
    await tester.pumpWidget(
      wrap(
        DiffGitActions(
          onStageHunk: (_, _) async {},
          onRevertHunk: (_, _) async {},
        ),
      ),
    );
    expect(find.byKey(const Key('diff-stage-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-revert-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-unstage-hunk-0')), findsNothing);
  });

  testWidgets('staged shows unstage per hunk', (tester) async {
    await tester.pumpWidget(
      wrap(DiffGitActions(onUnstageHunk: (_, _) async {})),
    );
    expect(find.byKey(const Key('diff-unstage-hunk-0')), findsOneWidget);
    expect(find.byKey(const Key('diff-stage-hunk-0')), findsNothing);
  });

  testWidgets('busy gutter ignores taps', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      wrap(
        DiffGitActions(
          onStageHunk: (_, _) async => tapped = true,
          busy: true,
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('diff-stage-hunk-0')));
    await tester.pump();
    expect(tapped, isFalse);
  });
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/widgets/diff/diff_hunk_action_gutter_test.dart`
Expected: FAIL — file does not exist.

- [ ] **Step 3: Implement the gutter**

Create `client/lib/widgets/diff/diff_hunk_action_gutter.dart`:

```dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/diff/diff_model.dart';
import 'diff_git_actions.dart';

/// `+` / `>>` / `−` controls aligned to each diff block.
///
/// Reused by the side-by-side ribbon and the unified rail so both layouts keep
/// identical hit targets and keys.
class DiffHunkActionGutter extends StatelessWidget {
  const DiffHunkActionGutter({
    required this.result,
    required this.blocks,
    required this.scrollOffset,
    required this.lineHeight,
    required this.topPadding,
    this.actions = const DiffGitActions(),
    super.key,
  });

  static const double width = 56;
  static const double _button = 20;

  final DiffResult result;
  final List<DiffBlock> blocks;
  final double scrollOffset;
  final double lineHeight;
  final double topPadding;
  final DiffGitActions actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: ClipRect(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final block in blocks)
              Positioned(
                top:
                    topPadding +
                    ((block.startRow + block.endRow) / 2) * lineHeight -
                    scrollOffset -
                    _button / 2,
                right: 8,
                child: _blockActions(context, block, cs),
              ),
          ],
        ),
      ),
    );
  }

  Widget _blockActions(
    BuildContext context,
    DiffBlock block,
    ColorScheme cs,
  ) {
    final l10n = context.l10n;
    final row = <Widget>[];
    void add({
      required String key,
      required IconData icon,
      required String tooltip,
      required Future<void> Function(DiffResult, DiffBlock)? callback,
    }) {
      if (callback == null) return;
      row.add(
        _GutterButton(
          key: Key(key),
          icon: icon,
          tooltip: tooltip,
          enabled: !actions.busy,
          onTap: () => unawaited(callback(result, block)),
        ),
      );
    }

    add(
      key: 'diff-stage-hunk-${block.startRow}',
      icon: Icons.add,
      tooltip: l10n.git.stageHunk,
      callback: actions.onStageHunk,
    );
    add(
      key: 'diff-revert-hunk-${block.startRow}',
      icon: Icons.unfold_more,
      tooltip: l10n.git.revertHunk,
      callback: actions.onRevertHunk,
    );
    add(
      key: 'diff-unstage-hunk-${block.startRow}',
      icon: Icons.remove,
      tooltip: l10n.git.unstageHunk,
      callback: actions.onUnstageHunk,
    );
    if (row.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: row);
  }
}
```

`_GutterButton` is a compact 20×20 `TpIconButton`:

```dart
class _GutterButton extends StatelessWidget {
  const _GutterButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TpIconButton(
      icon: icon,
      tooltip: tooltip,
      size: DiffHunkActionGutter._button,
      compact: true,
      color: Theme.of(context).colorScheme.tpIconMuted,
      enabled: enabled,
      onTap: enabled ? onTap : null,
    );
  }
}
```

- [ ] **Step 4: Replace the apply gutter in side-by-side**

In `client/lib/widgets/diff/side_by_side_diff_view.dart`:

1. Constructor: add `this.gitActions = const DiffGitActions(),` and a field.
2. `_ribbonGap`: widen the ribbon when hunk actions are present and replace `DiffHunkApplyGutter` with:

```dart
    final gutterWidth = widget.gitActions.hasHunkActions ? 56.0 : 24.0;
```

```dart
                    if (widget.gitActions.hasHunkActions)
                      DiffHunkActionGutter(
                        result: _result,
                        blocks: _result.blocks,
                        scrollOffset: offset,
                        lineHeight: lineHeight,
                        topPadding: _kEditorTopPadding,
                        actions: widget.gitActions,
                      ),
```

`lineHeight` and `offset` are the existing locals in `_ribbonGap`. Delete the `writable`/`onApplyHunk` guard; the gutter renders nothing when no callbacks are set.

- [ ] **Step 5: Add the rail in unified**

In `client/lib/widgets/diff/unified_diff_view.dart`:

1. Constructor: add `this.gitActions = const DiffGitActions(),` and a field.
2. Wrap the editor row with a rail between the editor and the ruler (the pane already owns `blocks`, `_rows`, and the vertical scroller):

```dart
            Row(
              children: [
                Expanded(child: CodeEditor(...)),
                if (widget.gitActions.hasHunkActions)
                  ListenableBuilder(
                    listenable: _scroll.verticalScroller,
                    builder: (context, _) {
                      final scroller = _scroll.verticalScroller;
                      final offset = scroller.hasClients ? scroller.offset : 0.0;
                      return DiffHunkActionGutter(
                        result: DiffResult(rows: _rows, blocks: pane.blocks),
                        blocks: pane.blocks,
                        scrollOffset: offset,
                        lineHeight: _lineHeightCache,
                        topPadding: 5,
                        actions: widget.gitActions,
                      );
                    },
                  ),
                DiffOverviewRuler(...),
              ],
            ),
```

The gutter subtracts `scrollOffset` itself, so no extra padding math is needed. Keep `DiffOverviewRuler` last.

3. Delete `client/lib/widgets/diff/diff_hunk_apply_gutter.dart` and remove its import.

- [ ] **Step 6: Forward actions from `DiffViewer`**

Pass `gitActions: widget.gitActions` to `SideBySideDiffView` and `UnifiedDiffView` in `_buildBody`.

- [ ] **Step 7: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/widgets/diff/diff_hunk_action_gutter_test.dart test/widgets/diff/side_by_side_diff_writable_test.dart`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add client/lib/widgets/diff client/test/widgets/diff
git commit -m "feat(diff): per-hunk stage, unstage and revert controls"
```

---

### Task 12: Diff-page git wiring, dirty guard and right-click menu

**Files:**
- Modify: `client/lib/cubits/editor_cubit.dart`
- Test: `client/test/cubits/editor_cubit_test.dart`
- Create: `client/lib/widgets/file_tree/file_path_operations.dart`
- Modify: `client/lib/widgets/file_tree/file_tree_context_menu.dart`
- Create: `client/lib/widgets/diff/diff_context_menu.dart`
- Modify: `client/lib/pages/workbench/diff_editor_surface.dart`
- Modify: `client/lib/widgets/workbench/file_diff_surface_toggle.dart`

**Interfaces:**
- Produces:
  ```dart
  // EditorCubit
  Future<bool> discardDiffEdits(String workspaceId, String diffKey);
  void closeDiffsForPath(String workspaceId, String absolutePath);

  // file_diff_surface_toggle.dart
  ({GitCubit git, RuntimeContext workContext, String targetId})?
  resolveScmDiffContext(BuildContext context, String absolutePath);
  String scmRelativePathFor(String absolutePath, String repoRoot, p.Context pathContext);

  // file_path_operations.dart
  Future<void> promptRenamePath(BuildContext context, {required FileTreeCubit cubit, required String path, required String currentName});
  Future<void> confirmDeletePath(BuildContext context, {required FileTreeCubit cubit, required String targetPath, required String targetName});
  Future<void> runFileTreeOp(BuildContext context, Future<void> Function() action, {required String success, VoidCallback? onSuccess});
  String mapFileTreeError(BuildContext context, String key);
  ```
- `gitCubitForAbsolutePath` now delegates to `resolveScmDiffContext`.

- [ ] **Step 1: Write the failing editor-cubit tests**

Append to the writable-diff group in `client/test/cubits/editor_cubit_test.dart`:

```dart
  test('discardDiffEdits resets the dirty canonical and reloads', () async {
    final cubit = EditorCubit(
      fs: InMemoryFilesystem(),
      storage: fakeHomeStorage(),
    );
    addTearDown(cubit.close);
    await cubit.bindWritableDiff(
      workspaceId: 'w',
      diffKey: '/repo/a.dart::scm.unstaged',
      absolutePath: '/repo/a.dart',
      lastLoadedCanonical: 'base\n',
    );
    cubit.updateDiffCanonical('/repo/a.dart::scm.unstaged', 'edited\n');
    expect(cubit.isDiffDirty('/repo/a.dart::scm.unstaged'), isTrue);

    await cubit.discardDiffEdits('w', '/repo/a.dart::scm.unstaged');

    expect(cubit.diffCanonicalFor('/repo/a.dart::scm.unstaged'), 'base\n');
    expect(cubit.isDiffDirty('/repo/a.dart::scm.unstaged'), isFalse);
  });

  test('closeDiffsForPath closes every diff of that file only', () async {
    final cubit = EditorCubit(
      fs: InMemoryFilesystem(),
      storage: fakeHomeStorage(),
    );
    addTearDown(cubit.close);
    cubit.openDiff(
      workspaceId: 'w',
      identity: const ScmDiffIdentity('/repo/a.dart', ScmDiffMode.unstaged),
      title: 'a.dart',
      diffText: '',
      reloadDiff: (_, _) async => '',
    );
    cubit.openDiff(
      workspaceId: 'w',
      identity: const ScmDiffIdentity('/repo/b.dart', ScmDiffMode.unstaged),
      title: 'b.dart',
      diffText: '',
      reloadDiff: (_, _) async => '',
    );

    cubit.closeDiffsForPath('w', '/repo/a.dart');

    final keys = cubit.state.bucket('w').openDiffs.keys;
    expect(keys, ['/repo/b.dart::scm.unstaged']);
  });
```

Remove the unused `reloads` variable if the linter flags it.

- [ ] **Step 2: Run the test to verify it fails**

Run: `cd client && dart run tool/run_tests.dart test/cubits/editor_cubit_test.dart`
Expected: FAIL — methods are undefined.

- [ ] **Step 3: Implement the editor helpers**

In `client/lib/cubits/editor_cubit.dart`, after `clearWritableDiff`:

```dart
  /// Drops uncommitted in-place edits for [diffKey] and reloads the diff from
  /// disk (used after discard/revert so the buffer matches the worktree).
  Future<bool> discardDiffEdits(String workspaceId, String diffKey) async {
    final handle = _writableDiffs[diffKey];
    if (handle != null) {
      handle.canonical = handle.lastLoadedCanonical;
      _syncDirtyDiffKey(workspaceId, diffKey);
    }
    return _reloadDiffAfterWrite(workspaceId, diffKey);
  }

  /// Closes every diff tab for [absolutePath] in [workspaceId], e.g. after the
  /// file was renamed or deleted from the diff context menu.
  void closeDiffsForPath(String workspaceId, String absolutePath) {
    final bucket = state.bucket(workspaceId);
    final keys = [
      for (final entry in bucket.openDiffs.entries)
        if (entry.value.absolutePath == absolutePath) entry.key,
    ];
    for (final key in keys) {
      closeDiff(workspaceId, key);
    }
  }
```

- [ ] **Step 4: Extract the file path operations**

Create `client/lib/widgets/file_tree/file_path_operations.dart` with the four helpers moved out of `file_tree_context_menu.dart`:

```dart
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/file_tree_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../utils/debounce/debounce.dart';
import '../app_toast/app_toast.dart';

Future<void> promptRenamePath(
  BuildContext context, {
  required FileTreeCubit cubit,
  required String path,
  required String currentName,
}) async {
  final l10n = context.l10n;
  final name = await showTpTextPromptDialog(
    context,
    title: l10n.fileTree.renameTitle,
    initialText: currentName,
    hintText: l10n.fileTree.createNameHint,
    confirmLabel: l10n.fileTree.rename,
  );
  if (!context.mounted || name == null || name.trim().isEmpty) return;
  await runFileTreeOp(
    context,
    () => cubit.renameItem(path, name),
    success: l10n.fileTree.renameDone,
  );
}

Future<void> confirmDeletePath(
  BuildContext context, {
  required FileTreeCubit cubit,
  required String targetPath,
  required String targetName,
}) async {
  final l10n = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => TpDialog(
      maxWidth: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.fileTree.deleteItemTitle),
          const SizedBox(height: 16),
          Text(l10n.fileTree.deleteItemConfirm(name: targetName)),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: throttledOnPressed('file_tree_delete', () {
                  Navigator.pop(ctx, true);
                }),
                child: Text(l10n.delete.delete),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await runFileTreeOp(
    context,
    () => cubit.deletePath(targetPath),
    success: l10n.fileTree.deleteDone,
  );
}

Future<void> runFileTreeOp(
  BuildContext context,
  Future<void> Function() action, {
  required String success,
  VoidCallback? onSuccess,
}) async {
  try {
    await action();
    if (!context.mounted) return;
    onSuccess?.call();
    AppToast.show(context, message: success, variant: TpToastVariant.success);
  } on FileTreeOperationException catch (e) {
    if (!context.mounted) return;
    AppToast.show(
      context,
      message: mapFileTreeError(context, e.message),
      variant: TpToastVariant.error,
    );
  } on Object catch (e) {
    if (!context.mounted) return;
    AppToast.show(
      context,
      message: e.toString(),
      variant: TpToastVariant.error,
    );
  }
}

String mapFileTreeError(BuildContext context, String key) {
  final l10n = context.l10n;
  return switch (key) {
    'invalid name' => l10n.fileTree.invalidName,
    'target already exists' => l10n.fileTree.itemExists,
    'source missing' => l10n.fileTree.sourceMissing,
    'invalid paste target' => l10n.fileTree.invalidPasteTarget,
    _ => key,
  };
}
```

In `file_tree_context_menu.dart`, replace `_promptRename(`, `_confirmDelete(`, `_runOp(` and `_mapError(` with the new names and delete the private copies. Remove imports that become unused (`debounce.dart`, `app_toast.dart` if nothing else uses them; keep them if other menu code still does).

- [ ] **Step 5: Create the diff context menu**

Create `client/lib/widgets/diff/diff_context_menu.dart`:

```dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'diff_git_actions.dart';

/// Right-click menu for the diff page: file operations plus the git actions
/// valid for this diff mode.
abstract final class DiffContextMenu {
  static Future<void> show({
    required BuildContext context,
    required TapDownDetails tapDetails,
    required String absolutePath,
    required String relativePath,
    required DiffGitActions actions,
    required VoidCallback onOpenFile,
    required VoidCallback onRename,
    required VoidCallback onDelete,
    required VoidCallback onOpenInFileManager,
    required VoidCallback onOpenInTerminal,
  }) async {
    final l10n = context.l10n;
    final specs = <TpActionMenuSpec>[
      TpActionMenuSpec.item(
        value: 'open',
        icon: Icons.file_open_outlined,
        label: l10n.git.openFile,
      ),
      TpActionMenuSpec.item(
        value: 'copy_path',
        icon: Icons.copy,
        label: l10n.git.copyPath,
      ),
      TpActionMenuSpec.item(
        value: 'copy_relative',
        icon: Icons.copy_all_outlined,
        label: l10n.fileTree.copyRelativePath,
      ),
      const TpActionMenuSpec.divider(),
      if (actions.onStageFile != null)
        TpActionMenuSpec.item(
          value: 'stage_file',
          icon: Icons.add,
          label: l10n.git.stageFile,
          enabled: !actions.busy,
        ),
      if (actions.onUnstageFile != null)
        TpActionMenuSpec.item(
          value: 'unstage_file',
          icon: Icons.remove,
          label: l10n.git.unstageFile,
          enabled: !actions.busy,
        ),
      if (actions.onDiscardFile != null)
        TpActionMenuSpec.item(
          value: 'discard_file',
          icon: Icons.undo,
          label: l10n.git.discard,
          destructive: true,
          enabled: !actions.busy,
        ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: 'rename',
        icon: Icons.drive_file_rename_outline,
        label: l10n.fileTree.rename,
      ),
      TpActionMenuSpec.item(
        value: 'delete',
        icon: Icons.delete_outline,
        label: l10n.delete.delete,
        destructive: true,
      ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: 'file_manager',
        icon: Icons.folder_open_outlined,
        label: l10n.fileTree.openInFileManager,
      ),
      TpActionMenuSpec.item(
        value: 'terminal',
        icon: Icons.terminal,
        label: l10n.fileTree.openInTerminal,
      ),
    ];
    final value = await showTpActionMenuFromSpecsAtTap<String>(
      context: context,
      tapDetails: tapDetails,
      specs: specs,
    );
    if (!context.mounted || value == null) return;
    switch (value) {
      case 'open':
        onOpenFile();
      case 'copy_path':
        await Clipboard.setData(ClipboardData(text: absolutePath));
      case 'copy_relative':
        await Clipboard.setData(ClipboardData(text: relativePath));
      case 'stage_file':
        await actions.onStageFile!();
      case 'unstage_file':
        await actions.onUnstageFile!();
      case 'discard_file':
        await actions.onDiscardFile!();
      case 'rename':
        onRename();
      case 'delete':
        onDelete();
      case 'file_manager':
        onOpenInFileManager();
      case 'terminal':
        onOpenInTerminal();
    }
  }
}
```

- [ ] **Step 6: Wire `DiffEditorSurface`**

In `client/lib/pages/workbench/diff_editor_surface.dart`:

1. Add imports: `package:path/path.dart as p`, `../../cubits/file_tree_cubit.dart`, `../../cubits/git_cubit.dart`, `../../models/git_status.dart`, `../../services/file_tree/workspace_file_tree_store.dart`, `../../services/git/git_repo_store.dart`, `../../services/workspace/workspace_tools_scope.dart`, `../../widgets/diff/diff_context_menu.dart`, `../../widgets/diff/diff_git_actions.dart`, `../../widgets/file_tree/file_path_operations.dart`, `../../widgets/workbench/file_diff_surface_toggle.dart`.

2. State fields:

```dart
  bool _gitBusy = false;
```

3. Resolve the git context for the current tab:

```dart
  ({GitCubit git, RuntimeContext workContext, String targetId})? _gitContext(
    DiffTabState tab,
  ) {
    final scope = WorkspaceToolsScope.maybeOf(context);
    if (scope == null) return null;
    return resolveScmDiffContext(context, tab.absolutePath);
  }
```

4. Build actions from the identity mode:

```dart
  DiffGitActions _actionsFor(DiffTabState tab) {
    final identity = tab.identity;
    if (identity is! ScmDiffIdentity) return const DiffGitActions();
    final resolved = _gitContext(tab);
    if (resolved == null) return const DiffGitActions();
    final mode = identity.mode;
    final ctx = resolved.workContext.filesystem.pathContext;
    final relative = scmRelativePathFor(
      tab.absolutePath,
      resolved.git.state.repoRoot,
      ctx,
    );
    if (relative.isEmpty) return const DiffGitActions();

    Future<void> run(Future<bool> Function() op, String failure) async {
      setState(() => _gitBusy = true);
      try {
        final ok = await op();
        if (!ok && mounted) {
          AppToast.show(
            context,
            message: failure,
            variant: TpToastVariant.error,
          );
        }
      } finally {
        if (mounted) setState(() => _gitBusy = false);
      }
      if (!mounted) return;
      await context.read<EditorCubit>().retryDiffReload(
        widget.workspaceId,
        widget.diffKey,
      );
    }

    Future<void> stageHunk(DiffResult result, DiffBlock block) => run(
      () => resolved.git.stageHunk(relative, result, block),
      context.l10n.git.stageFailed(
        error: resolved.git.state.errorMessage ?? '',
      ),
    );
    Future<void> unstageHunk(DiffResult result, DiffBlock block) => run(
      () => resolved.git.unstageHunk(relative, result, block),
      context.l10n.git.unstageFailed(
        error: resolved.git.state.errorMessage ?? '',
      ),
    );
    Future<void> revertHunk(DiffResult result, DiffBlock block) async {
      final editor = context.read<EditorCubit>();
      var discardDirty = false;
      if (editor.isDiffDirty(widget.diffKey)) {
        final confirmed = await _confirmDiscardDiffEdits(context);
        if (!confirmed || !mounted) return;
        discardDirty = true;
      }
      await editor.applyDiffHunk(
        workspaceId: widget.workspaceId,
        diffKey: widget.diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: discardDirty,
      );
    }

    return switch (mode) {
      ScmDiffMode.staged => DiffGitActions(
        busy: _gitBusy,
        onUnstageFile: () => run(
          () => resolved.git.unstageFile(
            _changeFor(relative, staged: true),
          ),
          context.l10n.git.unstageFailed(
            error: resolved.git.state.errorMessage ?? '',
          ),
        ),
        onUnstageHunk: unstageHunk,
      ),
      ScmDiffMode.unstaged || ScmDiffMode.unversioned => DiffGitActions(
        busy: _gitBusy,
        onStageFile: () => run(
          () => resolved.git.stageFile(
            _changeFor(relative, staged: false),
          ),
          context.l10n.git.stageFailed(
            error: resolved.git.state.errorMessage ?? '',
          ),
        ),
        onDiscardFile: () async {
          final confirmed = await _confirmDiscardFile(context, relative);
          if (!confirmed || !mounted) return;
          await run(
            () async {
              await resolved.git.discard(
                _changeFor(
                  relative,
                  staged: false,
                  untracked: mode == ScmDiffMode.unversioned,
                ),
              );
              return true;
            },
            context.l10n.git.discardFailed(
              error: resolved.git.state.errorMessage ?? '',
            ),
          );
          if (!mounted) return;
          await context.read<EditorCubit>().discardDiffEdits(
            widget.workspaceId,
            widget.diffKey,
          );
        },
        onStageHunk: stageHunk,
        onRevertHunk: revertHunk,
      ),
      ScmDiffMode.changes => const DiffGitActions(),
    };
  }

  GitFileChange _changeFor(
    String relativePath, {
    required bool staged,
    bool untracked = false,
  }) => GitFileChange(
    path: relativePath,
    kind: untracked ? GitChangeKind.untracked : GitChangeKind.modified,
    staged: staged,
  );
```

Add the two confirmations:

```dart
  Future<bool> _confirmDiscardFile(
    BuildContext context,
    String path,
  ) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(
              title: l10n.git.confirmDiscardFileTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.git.confirmDiscardFileBody(path: path)),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(l10n.git.discard),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return ok == true;
  }
```

(`_confirmDiscardDiffEdits` already exists in this file.)

5. In `build`, compute `final gitActions = _actionsFor(tab);`, pass `gitActions: gitActions` to `DiffViewer.fromUnifiedDiff`, and pass:

```dart
        onSecondaryTapDown: (details) => unawaited(
          DiffContextMenu.show(
            context: context,
            tapDetails: details,
            absolutePath: tab.absolutePath,
            relativePath: relativePathForMenu,
            actions: gitActions,
            onOpenFile: () => unawaited(
              context.read<WorkbenchEditorOpener>().openFile(
                widget.workspaceId,
                tab.absolutePath,
                fs: resolved.workContext.filesystem,
              ),
            ),
            onRename: () => unawaited(
              promptRenamePath(
                context,
                cubit: _fileTreeCubit(tab),
                path: tab.absolutePath,
                currentName: p.basename(tab.absolutePath),
              ),
            ),
            onDelete: () => unawaited(
              confirmDeletePath(
                context,
                cubit: _fileTreeCubit(tab),
                targetPath: tab.absolutePath,
                targetName: p.basename(tab.absolutePath),
              ),
            ),
            onOpenInFileManager: () => unawaited(
              _revealPath(resolved, tab.absolutePath),
            ),
            onOpenInTerminal: () => unawaited(
              _openTerminal(resolved, tab.absolutePath),
            ),
          ),
        ),
```

`_fileTreeCubit(tab)` resolves the store:

```dart
  FileTreeCubit _fileTreeCubit(DiffTabState tab) {
    final resolved = _gitContext(tab)!;
    return context.read<WorkspaceFileTreeStore>().cubitFor(
      widget.workspaceId,
      targetId: resolved.targetId,
      fs: resolved.workContext.filesystem,
    );
  }
```

`_revealPath` and `_openTerminal` use the same helpers as the file-tree menu:

```dart
  Future<void> _revealPath(
    ({GitCubit git, RuntimeContext workContext, String targetId}) resolved,
    String absolutePath,
  ) => FilePathActions.revealInFileManager(
    targetPath: absolutePath,
    isDirectory: false,
    remoteFileManagerActions:
        resolved.workContext.mode != StorageBackendMode.native,
    workContext: resolved.workContext,
  );

  Future<void> _openTerminal(
    ({GitCubit git, RuntimeContext workContext, String targetId}) resolved,
    String absolutePath,
  ) async {
    final dir = resolved.workContext.filesystem.pathContext.dirname(
      absolutePath,
    );
    final ok = await openWorkspaceTerminalAtPath(
      context: context,
      workspaceId: widget.workspaceId,
      targetPath: dir,
      isDirectory: true,
    );
    if (!mounted || ok) return;
    AppToast.show(
      context,
      message: context.l10n.fileTree.openInTerminalFailed,
      variant: TpToastVariant.error,
    );
  }
```

Add imports for `../../services/io/file_path_actions.dart` and `../../services/workbench/open_workspace_terminal_at_path.dart`.

In `build`, compute the menu paths before the `DiffViewer`:

```dart
    final resolved = _gitContext(tab);
    final relativeForMenu = resolved == null
        ? tab.absolutePath
        : scmRelativePathFor(
            tab.absolutePath,
            resolved.git.state.repoRoot,
            resolved.workContext.filesystem.pathContext,
          );
```

Use `relativePath: relativeForMenu` in the menu, and gate the gesture with `onSecondaryTapDown: resolved == null ? null : (details) => ...`.

6. Guard the whole action bundle: when `resolveScmDiffContext` returns null, `_actionsFor` returns an empty bundle and the menu still offers file operations (rename/delete/reveal) but no git items.

7. After a successful delete, close the tabs:

```dart
      final ok = await ...;
      if (ok) {
        await context.read<EditorCubit>().discardDiffEdits(
          widget.workspaceId,
          widget.diffKey,
        );
      }
```

`confirmDeletePath` already shows success by name; wrap the delete callback so it also calls `context.read<EditorCubit>().closeDiffsForPath(widget.workspaceId, tab.absolutePath)`.

- [ ] **Step 7: Delegate `gitCubitForAbsolutePath`**

In `client/lib/widgets/workbench/file_diff_surface_toggle.dart`, move `resolveScmDiffContext` and `scmRelativePathFor` here (they are imported by the panel and the diff surface), then:

```dart
GitCubit? gitCubitForAbsolutePath(BuildContext context, String absolutePath) =>
    resolveScmDiffContext(context, absolutePath)?.git;
```

Delete the duplicated copies from `git_source_control_panel.dart`, import `../../widgets/workbench/file_diff_surface_toggle.dart` there, and add `../../services/storage/runtime_context.dart` to that file's imports. Use `workContext.filesystem.pathContext` (never a host `p.Context()`) in `switchFileDiffSurface`:

```dart
  final resolved = resolveScmDiffContext(context, absolutePath);
  if (resolved == null) return false;
  final root = resolved.git.state.repoRoot;
  final relative = scmRelativePathFor(
    absolutePath,
    root,
    resolved.workContext.filesystem.pathContext,
  );
  if (relative.isEmpty) return false;
```

- [ ] **Step 8: Run the tests**

Run: `cd client && dart run tool/run_tests.dart test/cubits/editor_cubit_test.dart test/widgets/diff test/widgets/workbench`
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add client/lib/cubits/editor_cubit.dart client/lib/widgets/diff/diff_context_menu.dart client/lib/widgets/workbench/file_diff_surface_toggle.dart client/lib/widgets/file_tree/file_path_operations.dart client/lib/widgets/file_tree/file_tree_context_menu.dart client/lib/pages/workbench/diff_editor_surface.dart client/test/cubits/editor_cubit_test.dart
git commit -m "feat(diff): wire git actions, dirty guard and context menu"
```

---

### Task 13: Verification and cleanup

**Files:** none new; verification only.

- [ ] **Step 1: Static analysis**

Run: `cd client && flutter analyze`
Expected: No issues found.

- [ ] **Step 2: Targeted suites**

Run:

```bash
cd client && dart run tool/run_tests.dart \
  test/services/git test/services/diff test/models/diff_identity_test.dart \
  test/cubits/git_cubit_test.dart test/cubits/git_cubit_generate_commit_test.dart \
  test/cubits/editor_cubit_test.dart test/widgets/git test/widgets/diff test/widgets/workbench
```

Expected: all PASS.

- [ ] **Step 3: Full suite in the background**

Run: `cd client && dart run tool/run_tests.dart` (background). Expected: green before delivery.

- [ ] **Step 4: Manual app verification**

Launch the app with the `run` skill and verify, in a repo with staged, unstaged, and untracked files:

1. The panel shows three sections; checking a Changes row moves it to Staged; unchecking a Staged row moves it back to Changes.
2. A partially staged file appears in both sections with independent diffs (Staged opens index-vs-HEAD; Changes opens worktree-vs-index).
3. Commit uses only staged content; Commit is disabled when Staged is empty (amend still works).
4. Diff page shows Stage/Unstage and Discard buttons for the matching mode, a `+` per hunk in an unstaged diff, `−` per hunk in a staged diff, and `>>` reverts a hunk in the working tree.
5. Reverting a dirty diff asks for confirmation; after revert the buffer matches disk and the diff reloads.
6. Right-clicking the diff page offers open/copy/rename/delete/file-manager/terminal plus the git actions; renaming or deleting closes the stale diff tab.
7. An untracked file opens an editable unversioned diff; staging it moves it to Staged.

- [ ] **Step 5: Final commit**

```bash
git status --short
git add client
git commit -m "chore(git): verify index staging end to end"
```

Only commit if Step 1–4 produced changes worth keeping (e.g. formatting); otherwise skip this commit.

---

## Plan Self-Review

**Spec coverage**

| Spec section | Task |
|---|---|
| §4.1 GitService API (`diffStaged`, `diffUnstaged`, `readIndexText`, `hasHeadEntry`, `stagePaths`, `unstagePaths`, `stageBlob`, `discardPath`) | 1, 2 |
| §4.1 commit from index (`commitAmend`, `diffStagedPaths`) | 3, 7 |
| §4.2 index mode resolution | 2 |
| §4.3 `applyRightToLeft` | 4 |
| §4.4 unversioned mode, runtime identity | 5 |
| §5 cubit index state and ops | 6, 7 |
| §6 panel three sections | 6, 9 |
| §7 diff page actions | 10, 11, 12 |
| §8 l10n | 8 |
| §9 tests | every task; full suite in 13 |
| §11 order | Tasks 1→12 |

**Placeholder scan:** no TBD/TODO/"implement later"; every code step carries code, every run step an exact command and expected result.

**Type consistency:** `GitChangesSection.staged` (Task 6) is used by `stageSection`/`unstageSection` (Task 7) and the tree keys `staged:file:` (Task 9). `DiffGitActions.onStageHunk(DiffResult, DiffBlock)` (Task 10) matches `stageHunk(String, DiffResult, DiffBlock)` (Task 7) and `DiffHunkActionGutter.result` (Task 11). `ScmDiffIdentity.repoRoot/targetId` (Task 5) are populated by `resolveScmDiffContext` (Task 9, moved to Task 12's file).

**Known risk:** `DiffEditorSurface._actionsFor` reads `resolved.git.state.errorMessage` right after the mutation; `_mutate` refreshes and surfaces the error, so the toast text is populated by the time `run` formats it. If the refresh clears it first, fall back to a generic string (`stageFailed` with `error: ''`).

---

## Execution Handoff

**Plan complete and saved to `docs/superpowers/plans/2026-12-11-git-index-staging.md`. Two execution options:**

**1. Subagent-Driven (recommended)** — I dispatch a fresh subagent per task, review between tasks, fast iteration

**2. Inline Execution** — Execute tasks in this session using executing-plans, batch execution with checkpoints

**Which approach?**
