import 'dart:convert';

import '../../models/git_status.dart';
import '../../utils/logging/logger.dart';
import '../storage/runtime_context.dart';
import 'git_command_runner.dart';

export 'git_command_runner.dart'
    show GitCommandRunner, gitCommandRunnerForContext;

/// Thrown when a git command exits non-zero; [message] carries stderr.
class GitException implements Exception {
  GitException(this.message);
  final String message;
  @override
  String toString() => 'GitException: $message';
}

/// Runs `git` for the source control panel on the active storage backend
/// (native, WSL, or SSH remote host).
class GitService {
  GitService({GitCommandRunner? runner})
    : _runner = runner ?? LocalGitCommandRunner();

  /// Builds a service for [ctx]'s storage backend (local / WSL / SSH).
  factory GitService.forContext(RuntimeContext ctx) =>
      GitService(runner: gitCommandRunnerForContext(ctx));

  /// Test seam: when set, the default [GitCubit] builds this instead of a
  /// real process-backed service, so widget tests never spawn `git` (mirrors
  /// the home-storage test injection). See `setUpTestAppStorage`.
  static GitService Function()? debugOverrideFactory;

  final GitCommandRunner _runner;

  /// Cap on the concatenated per-path diff passed to the commit-message prompt;
  /// mirrors the truncation `stagedDiff` previously applied.
  static const int _diffPromptMaxChars = 12000;

  /// Resets static caches on local/remote runners. Tests call this in setUp.
  static void debugResetExecutableCache() {
    configuredGitExecutable = null;
    LocalGitCommandRunner.debugResetExecutableCache();
    RemoteGitCommandRunner.debugResetAvailabilityCache();
  }

  Future<bool> get isAvailable => _runner.isAvailable;

  /// Runs `git -C dir <args>`; throws [GitException] on non-zero exit.
  Future<String> _run(String dir, List<String> args) async {
    final result = await _runner.runInDirectory(dir, args);
    if (result.exitCode != 0) {
      final err = result.stderr.trim();
      final out = result.stdout.trim();
      final detail = err.isEmpty ? out : err;
      appLogger.d('[Git] ${args.join(' ')} exit ${result.exitCode}: $detail');
      throw GitException(detail.isEmpty ? 'git ${args.first} failed' : detail);
    }
    return result.stdout;
  }

  /// Parses `git status --porcelain=v2 --branch` into a [GitRepoStatus].
  ///
  /// Returns [GitRepoStatus.notARepository] when [dir] is outside a work tree.
  Future<GitRepoStatus> status(String dir) async {
    if (!await isAvailable) {
      throw GitException('git executable not found on PATH');
    }
    final probe = await _runner.runInDirectory(dir, [
      'rev-parse',
      '--is-inside-work-tree',
    ]);
    if (probe.exitCode != 0 || probe.stdout.trim() != 'true') {
      return GitRepoStatus.notARepository;
    }

    final out = await _run(dir, [
      'status',
      '--porcelain=v2',
      '--branch',
      '--untracked-files=all',
    ]);
    return _parseStatus(out);
  }

  static GitRepoStatus _parseStatus(String out) {
    String? branch;
    String? headHash;
    String? upstream;
    var ahead = 0;
    var behind = 0;
    var hasCommits = true;
    final staged = <GitFileChange>[];
    final unstaged = <GitFileChange>[];

    for (final line in const LineSplitter().convert(out)) {
      if (line.isEmpty) continue;
      if (line.startsWith('# ')) {
        final header = line.substring(2);
        if (header.startsWith('branch.oid ')) {
          final value = header.substring('branch.oid '.length).trim();
          if (value == '(initial)') {
            hasCommits = false;
          } else {
            headHash = value;
          }
        } else if (header.startsWith('branch.head ')) {
          final value = header.substring('branch.head '.length).trim();
          if (value == '(initial)') {
            hasCommits = false;
          }
          branch = value == '(detached)' || value == '(initial)' ? null : value;
        } else if (header.startsWith('branch.upstream ')) {
          upstream = header.substring('branch.upstream '.length).trim();
        } else if (header.startsWith('branch.ab ')) {
          // Format: "+<ahead> -<behind>"
          for (final tok
              in header
                  .substring('branch.ab '.length)
                  .trim()
                  .split(RegExp(r'\s+'))) {
            final n = int.tryParse(tok.substring(1)) ?? 0;
            if (tok.startsWith('+')) ahead = n;
            if (tok.startsWith('-')) behind = n;
          }
        }
        continue;
      }
      final type = line[0];
      if (type == '?') {
        // "? <path>"
        unstaged.add(
          GitFileChange(
            path: line.substring(2),
            kind: GitChangeKind.untracked,
            staged: false,
          ),
        );
      } else if (type == 'u') {
        // Unmerged: "u <XY> ... <path>"
        final path = line.split(' ').last;
        unstaged.add(
          GitFileChange(
            path: path,
            kind: GitChangeKind.conflicted,
            staged: false,
          ),
        );
      } else if (type == '1' || type == '2') {
        _parseTrackedEntry(line, type, staged, unstaged);
      }
    }

    return GitRepoStatus(
      isRepository: true,
      branch: branch,
      headHash: headHash,
      upstream: upstream,
      ahead: ahead,
      behind: behind,
      hasCommits: hasCommits,
      staged: staged,
      unstaged: unstaged,
    );
  }

  /// Parses an ordinary ("1") or renamed/copied ("2") changed entry.
  ///
  /// Field 2 is the two-char XY status; X is the index (staged) state and Y
  /// the worktree (unstaged) state. A path may appear in both areas.
  static void _parseTrackedEntry(
    String line,
    String type,
    List<GitFileChange> staged,
    List<GitFileChange> unstaged,
  ) {
    final parts = line.split(' ');
    if (parts.length < 9) return;
    final xy = parts[1];
    final x = xy[0];
    final y = xy[1];

    final sub = parts[2];
    final mode = parts[3];
    final isSubmodule = sub.startsWith('S') || mode == '160000';
    final submoduleCommitChanged =
        isSubmodule && sub.length > 1 && sub[1] == 'C';
    final submoduleWorktreeDirty =
        isSubmodule &&
        ((sub.length > 2 && sub[2] == 'M') ||
            (sub.length > 3 && sub[3] == 'U'));

    String path;
    String? originalPath;
    if (type == '2') {
      // "2 <xy> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>\t<orig>"
      final tail = parts.sublist(9).join(' ');
      final tabIdx = tail.indexOf('\t');
      if (tabIdx >= 0) {
        path = tail.substring(0, tabIdx);
        originalPath = tail.substring(tabIdx + 1);
      } else {
        path = tail;
      }
    } else {
      path = parts.sublist(8).join(' ');
    }

    if (x != '.') {
      staged.add(
        GitFileChange(
          path: path,
          originalPath: originalPath,
          kind: _kindFromCode(x),
          staged: true,
          isSubmodule: isSubmodule,
          submoduleCommitChanged: submoduleCommitChanged,
          submoduleWorktreeDirty: submoduleWorktreeDirty,
        ),
      );
    }
    if (y != '.') {
      unstaged.add(
        GitFileChange(
          path: path,
          originalPath: originalPath,
          kind: _kindFromCode(y),
          staged: false,
          isSubmodule: isSubmodule,
          submoduleCommitChanged: submoduleCommitChanged,
          submoduleWorktreeDirty: submoduleWorktreeDirty,
        ),
      );
    }
  }

  static GitChangeKind _kindFromCode(String code) => switch (code) {
    'A' => GitChangeKind.added,
    'D' => GitChangeKind.deleted,
    'R' => GitChangeKind.renamed,
    'C' => GitChangeKind.renamed,
    'M' => GitChangeKind.modified,
    _ => GitChangeKind.modified,
  };

  /// Uncommitted diff for [relativePath]: working tree vs HEAD (staged +
  /// unstaged combined). Untracked paths use `--no-index` against `/dev/null`.
  Future<String> diffAgainstHead(
    String dir,
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
    bool untracked = false,
  }) async {
    final context = fullContext ? '-U1000000' : null;
    if (untracked) {
      return _runDiff(dir, [
        'diff',
        '--no-index',
        '--no-color',
        if (ignoreWhitespace) '-w',
        if (context != null) context,
        '/dev/null',
        relativePath,
      ]);
    }
    return _runDiff(dir, [
      'diff',
      'HEAD',
      '--no-color',
      if (ignoreWhitespace) '-w',
      if (context != null) context,
      '--',
      relativePath,
    ]);
  }

  /// `git diff` exits 1 when the sides differ; treat that as success and return
  /// stdout. Other non-zero exits still throw [GitException].
  Future<String> _runDiff(String dir, List<String> args) async {
    final result = await _runner.runInDirectory(dir, args);
    if (result.exitCode == 0 || result.exitCode == 1) {
      return result.stdout;
    }
    final err = result.stderr.trim();
    final out = result.stdout.trim();
    final detail = err.isEmpty ? out : err;
    appLogger.d('[Git] ${args.join(' ')} exit ${result.exitCode}: $detail');
    throw GitException(detail.isEmpty ? 'git ${args.first} failed' : detail);
  }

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

  /// Resolves [spec] with `git rev-parse --verify --quiet`.
  ///
  /// Returns stdout decoded on exit 0 and null on exit 1 (the object is
  /// genuinely absent). Any other exit is a real failure (not a repository,
  /// transport error, …) and throws [GitException] carrying stderr, so an
  /// absent object is never confused with a failed probe.
  Future<String?> _revParseVerify(String dir, String spec) async {
    final result = await _runRaw(
      dir,
      ['rev-parse', '--verify', '--quiet', spec],
      allowFailure: true,
    );
    if (result.succeeded) return _decodeRaw(result);
    if (result.exitCode == 1) return null;
    final stderr = result.stderr.trim();
    throw GitException(
      stderr.isEmpty
          ? 'git rev-parse --verify --quiet $spec failed '
                '(${result.exitCode})'
          : stderr,
    );
  }

  /// Index text for [relativePath]. Returns `''` when the path has no index
  /// entry (untracked/new file); unrelated git failures throw.
  Future<String> readIndexText(String dir, String relativePath) async {
    final spec = ':$relativePath';
    if (await _revParseVerify(dir, spec) == null) return '';
    // The index entry exists, so a failure here is a real error: propagate it
    // rather than reporting an empty file.
    return _decodeRaw(await _runRaw(dir, ['cat-file', 'blob', spec]));
  }

  /// True when HEAD records an entry for [relativePath]. False on an unborn
  /// branch (HEAD cannot be resolved); unrelated git failures throw.
  Future<bool> hasHeadEntry(String dir, String relativePath) async {
    if (await _revParseVerify(dir, 'HEAD') == null) return false;
    return await _revParseVerify(dir, 'HEAD:$relativePath') != null;
  }

  /// Concatenated HEAD-vs-worktree diffs for [paths], each path handled like
  /// [diffAgainstHead] (untracked via --no-index). Used to summarize the
  /// selected changes for a generated commit message.
  ///
  /// Paths listed in [untrackedPaths] are diffed as untracked (`--no-index`
  /// against `/dev/null`); everything else diffs against HEAD. A path whose
  /// diff throws (e.g. a stale untracked path deleted since the last status)
  /// is skipped without aborting the rest.
  Future<String> diffSelectedPaths(
    String dir,
    List<String> paths, {
    Set<String> untrackedPaths = const {},
  }) async {
    final parts = <String>[];
    for (final path in paths) {
      String? d;
      try {
        d = await diffAgainstHead(
          dir,
          path,
          untracked: untrackedPaths.contains(path),
        );
      } on GitException {
        d = null; // stale path (deleted since last status); skip
      }
      if (d != null && d.isNotEmpty) parts.add(d);
    }
    var joined = parts.join('\n');
    if (joined.length > _diffPromptMaxChars) {
      joined =
          '${joined.substring(0, _diffPromptMaxChars)}\n[diff truncated: '
          '${joined.length - _diffPromptMaxChars} more characters]';
    }
    return joined;
  }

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

  /// Initializes [dir] as a Git repository.
  Future<void> init(String dir) async {
    await _run(dir, ['init']);
  }

  /// Checks out the submodule at [relativePath] inside [dir].
  Future<void> initSubmodule(String dir, String relativePath) =>
      _run(dir, ['submodule', 'update', '--init', '--', relativePath]);

  /// Discards all unstaged changes to tracked files. Untracked files are
  /// left alone (they would need `git clean`, which is destructive).
  Future<void> discardAll(String dir) => _run(dir, ['restore', '.']);

  /// Discards changes under [folderPath]. Tracked paths use `git restore`;
  /// untracked paths use `git clean -ffd` (double `-f` so nested git
  /// directories are removed too). [changes] is the current status snapshot
  /// for paths in that folder; an empty list is a no-op.
  Future<void> discardFolder(
    String dir,
    String folderPath, {
    List<GitFileChange> changes = const [],
  }) async {
    var restoreTracked = false;
    var cleanUntracked = false;
    for (final change in changes) {
      if (change.kind == GitChangeKind.untracked) {
        cleanUntracked = true;
      } else {
        restoreTracked = true;
      }
    }
    if (restoreTracked) {
      await _run(dir, ['restore', '--', folderPath]);
    }
    if (cleanUntracked) {
      await _run(dir, ['clean', '-ffd', '--', folderPath]);
    }
  }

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
    if (text.isEmpty && (fileMissing || removeIndexEntryWhenEmpty)) {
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

  Future<void> commit(String dir, String message) =>
      _run(dir, ['commit', '-m', message]);

  /// Stages [paths] then commits exactly those paths. `git add` handles
  /// untracked and deleted files; `git commit -- <paths>` restricts the commit
  /// to the selected set, leaving any other index entries alone.
  Future<void> commitSelected(
    String dir,
    String message,
    List<String> paths,
  ) async {
    await _run(dir, ['add', '--', ...paths]);
    await _run(dir, ['commit', '-m', message, '--', ...paths]);
  }

  /// Stages [paths] (when non-empty) then amends the HEAD commit, optionally
  /// restricting the amend to those paths. Empty [paths] rewrites only the
  /// commit message.
  Future<void> commitAmend(
    String dir,
    String message,
    List<String> paths,
  ) async {
    if (paths.isNotEmpty) {
      await _run(dir, ['add', '--', ...paths]);
      await _run(dir, ['commit', '--amend', '-m', message, '--', ...paths]);
    } else {
      await _run(dir, ['commit', '--amend', '-m', message]);
    }
  }

  /// Subject + body of the HEAD commit, trailing whitespace stripped.
  /// Throws [GitException] when HEAD does not exist (unborn branch).
  Future<String> headCommitMessage(String dir) async {
    final out = await _run(dir, ['log', '-1', '--pretty=format:%B']);
    return out.trim();
  }

  Future<void> push(String dir) => _run(dir, ['push']);

  Future<void> pull(String dir) => _run(dir, ['pull']);

  /// 手动 fetch（源代码管理面板按钮）。无 GIT_TERMINAL_PROMPT=0 —— 用户主动
  /// 操作可接受凭证提示；后台自动刷新走 GitHistoryActions.fetchAllQuiet。
  Future<void> fetchAll(String dir) => _run(dir, ['fetch', '--all', '--prune']);

  /// Local branch names (current branch first is not guaranteed).
  Future<List<String>> branches(String dir) async {
    final out = await _run(dir, ['branch', '--format=%(refname:short)']);
    return const LineSplitter()
        .convert(out)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  /// Remote-tracking branch names (e.g. `origin/main`); omits `*/HEAD`.
  Future<List<String>> remoteBranches(String dir) async {
    final out = await _run(dir, ['branch', '-r', '--format=%(refname:short)']);
    return const LineSplitter()
        .convert(out)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.endsWith('/HEAD'))
        .toList();
  }

  Future<void> checkout(String dir, String name) =>
      _run(dir, ['checkout', name]);

  Future<void> createBranch(String dir, String name) =>
      _run(dir, ['checkout', '-b', name]);
}
