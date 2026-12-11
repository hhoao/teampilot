import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'dart:io';

import '../models/ai_feature_setting.dart';
import '../models/git_operation.dart';
import '../models/git_status.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../services/ai_generation/commit_message_prompt.dart';
import '../services/ai_generation/headless_ai_service.dart';
import '../services/cli/agent_capability_catalog.dart';
import '../services/diff/diff_hunk_applier.dart';
import '../services/diff/diff_model.dart';
import '../services/git/git_changes_visible_rows.dart';
import '../services/git/git_service.dart';
import '../services/io/filesystem.dart';
import '../services/io/local_filesystem.dart';
import '../services/storage/app_paths.dart';
import '../services/storage/home_storage.dart';
import '../services/storage/runtime_context.dart';

export '../services/git/git_changes_visible_rows.dart'
    show
        GitChangesTreeViewData,
        GitChangesVisibleRow,
        GitChangesSection,
        GitChangesSections;

class GitState extends Equatable {
  const GitState({
    this.repoRoot = '',
    this.gitAvailable = true,
    this.isLoading = false,
    this.operation,
    this.status = GitRepoStatus.notARepository,
    this.commitMessage = '',
    this.branches = const [],
    this.errorMessage,
    this.expandedFolderPaths = const {},
    this.stagedTreeView = const GitChangesTreeViewData(
      rows: [],
      selectedCount: 0,
      totalCount: 0,
    ),
    this.generatingCommitMessage = false,
    this.amend = false,
    this.changesTreeView = const GitChangesTreeViewData(
      rows: [],
      selectedCount: 0,
      totalCount: 0,
    ),
    this.unversionedTreeView = const GitChangesTreeViewData(
      rows: [],
      selectedCount: 0,
      totalCount: 0,
    ),
  });

  final String repoRoot;
  final bool gitAvailable;
  final bool isLoading;

  /// The operation currently in flight, if any. Drives the per-button spinner
  /// and disables the other actions (IDEA-style single VCS task).
  final GitOperation? operation;

  /// True while an operation (stage/commit/push/refresh/…) is running.
  bool get busy => operation != null;

  final GitRepoStatus status;
  final String commitMessage;
  final List<String> branches;
  final String? errorMessage;
  final Set<String> expandedFolderPaths;

  /// Flattened rows for the staged section (index vs HEAD).
  final GitChangesTreeViewData stagedTreeView;
  final bool generatingCommitMessage;

  /// IDEA-style: when true the next commit amends HEAD instead of creating a
  /// new commit (see [GitCubit.commit]).
  final bool amend;

  /// Flattened tracked-change rows for the changes section (worktree vs index).
  final GitChangesTreeViewData changesTreeView;

  /// Flattened rows for the unversioned-files section (new/untracked paths).
  final GitChangesTreeViewData unversionedTreeView;

  bool get isRepository => status.isRepository;

  /// True when every folder in the changes tree is expanded.
  bool get allChangeFoldersExpanded {
    final all = gitChangesAllFolderPaths([
      ...status.staged,
      ...status.unstaged,
    ]);
    return all.isNotEmpty && all.every(expandedFolderPaths.contains);
  }

  static const Object _unset = Object();

  GitState copyWith({
    String? repoRoot,
    bool? gitAvailable,
    bool? isLoading,
    Object? operation = _unset,
    GitRepoStatus? status,
    String? commitMessage,
    List<String>? branches,
    String? errorMessage,
    Set<String>? expandedFolderPaths,
    GitChangesTreeViewData? stagedTreeView,
    bool? generatingCommitMessage,
    bool? amend,
    GitChangesTreeViewData? changesTreeView,
    GitChangesTreeViewData? unversionedTreeView,
    bool clearError = false,
  }) {
    return GitState(
      repoRoot: repoRoot ?? this.repoRoot,
      gitAvailable: gitAvailable ?? this.gitAvailable,
      isLoading: isLoading ?? this.isLoading,
      operation: identical(operation, _unset)
          ? this.operation
          : operation as GitOperation?,
      status: status ?? this.status,
      commitMessage: commitMessage ?? this.commitMessage,
      branches: branches ?? this.branches,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      expandedFolderPaths: expandedFolderPaths ?? this.expandedFolderPaths,
      stagedTreeView: stagedTreeView ?? this.stagedTreeView,
      generatingCommitMessage:
          generatingCommitMessage ?? this.generatingCommitMessage,
      amend: amend ?? this.amend,
      changesTreeView: changesTreeView ?? this.changesTreeView,
      unversionedTreeView: unversionedTreeView ?? this.unversionedTreeView,
    );
  }

  @override
  List<Object?> get props => [
    repoRoot,
    gitAvailable,
    isLoading,
    operation,
    status,
    commitMessage,
    branches,
    errorMessage,
    expandedFolderPaths,
    stagedTreeView,
    generatingCommitMessage,
    amend,
    changesTreeView,
    unversionedTreeView,
  ];
}

/// Drives the source control panel for a single repository root.
///
/// The root tracks the active session cwd (see `RightToolsPanel`); mutating
/// operations refresh status on success and surface failures via
/// [GitState.errorMessage]. Runs git on the active storage backend (local,
/// WSL, or SSH).
class GitCubit extends Cubit<GitState> {
  GitCubit({
    required GitService service,
    HeadlessAiService? headless,
    required AgentCapabilityCatalog registry,
    HomeStorage? storage,
    Filesystem? filesystem,
    this.onHeadChanged,
    this.minOperationVisible = const Duration(milliseconds: 300),
  }) : _service = service,
       _fs = filesystem ?? LocalFilesystem(),
       _headless =
           headless ??
           HeadlessAiService(
             storage:
                 storage ??
                 HomeStorage(
                   RuntimeContext(
                     target: RuntimeTarget.local(),
                     filesystem: LocalFilesystem(),
                     home: Directory.systemTemp.path,
                     cwd: Directory.systemTemp.path,
                     appDataRoot: Directory.systemTemp.path,
                     paths: AppPaths(Directory.systemTemp.path),
                   ),
                 ),
             registry: registry,
           ),
       super(const GitState());

  final GitService _service;
  final Filesystem _fs;
  final HeadlessAiService _headless;

  /// Fired after a branch-affecting mutation succeeds; `repoRoot` is the repo
  /// whose HEAD moved. Used to keep worktree/branch labels fresh.
  final void Function(String repoRoot)? onHeadChanged;

  /// Minimum time an operation stays published so a sub-100 ms `git` call the
  /// user explicitly triggered still shows its spinner (IDEA-style). Tests
  /// pass [Duration.zero].
  final Duration minOperationVisible;

  /// Pinned while a source-control view or chip is displaying this cubit;
  /// [GitRepoStore] skips pinned cubits when evicting its LRU cache.
  bool get hasActiveListeners => _activeListeners.isNotEmpty;

  final Set<void Function()> _activeListeners = {};

  /// Registers a display owner (chip or body). The callback is only a token;
  /// state delivery continues through `BlocBuilder`/`BlocSelector`.
  void addListener(void Function() listener) => _activeListeners.add(listener);

  /// Unregisters a display owner.
  void removeListener(void Function() listener) =>
      _activeListeners.remove(listener);

  Future<void> _holdMinVisible(DateTime started) async {
    if (minOperationVisible <= Duration.zero) return;
    final elapsed = DateTime.now().difference(started);
    if (elapsed >= minOperationVisible) return;
    await Future<void>.delayed(minOperationVisible - elapsed);
  }

  /// Seeds [GitState.expandedFolderPaths] once after the first status load.
  bool _treeExpansionInitialized = false;

  /// Draft in the commit box before amend was checked; restored on uncheck.
  String? _messageBeforeAmend;

  /// Invalidates an in-flight HEAD-message fill when amend is toggled again.
  int _amendLoadGen = 0;

  @visibleForTesting
  void debugSetState(GitState next) => _publish(next, recomputeRows: false);

  void _publish(GitState next, {bool recomputeRows = true}) {
    var published = next;
    if (recomputeRows) {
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
    }
    if (published == state || isClosed) return;
    emit(published);
  }

  Future<void> setRepoRoot(String path) async {
    if (path == state.repoRoot) return;
    _treeExpansionInitialized = false;
    _branchesLoaded = false;
    _branchesInFlight = null;
    _publish(
      state.copyWith(
        repoRoot: path,
        operation: null,
        branches: const [],
        expandedFolderPaths: const {},
        stagedTreeView: const GitChangesTreeViewData(
          rows: [],
          selectedCount: 0,
          totalCount: 0,
        ),
        changesTreeView: const GitChangesTreeViewData(
          rows: [],
          selectedCount: 0,
          totalCount: 0,
        ),
        unversionedTreeView: const GitChangesTreeViewData(
          rows: [],
          selectedCount: 0,
          totalCount: 0,
        ),
        clearError: true,
      ),
      recomputeRows: false,
    );
    await refresh();
  }

  /// True while a `_runRefresh` chain is executing; a second [refresh] call sets
  /// [_refreshQueued] so exactly one trailing run catches up afterward.
  bool _refreshInFlight = false;
  bool _refreshQueued = false;

  /// Branch list is loaded lazily (see [ensureBranches]); reset per repo root.
  bool _branchesLoaded = false;

  /// Shared in-flight branch load, so concurrent [ensureBranches] calls (rapid
  /// picker opens / branch mutations) reuse one `git branch` instead of racing.
  Future<void>? _branchesInFlight;

  /// Refreshes git status, coalescing concurrent calls: at most one subprocess
  /// chain runs at a time, with a single trailing run if calls arrived while it
  /// was busy. On large repos `git status` can outlast the poll interval, so
  /// this prevents process pile-ups (mirrors orca's coalesced poll runner).
  ///
  /// [manual] marks a user-triggered refresh (toolbar button / repo switch): it
  /// publishes [GitOperation.refresh] and holds it for [minOperationVisible] so
  /// the button visibly spins. Background polls stay silent.
  Future<void> refresh({bool manual = false}) async {
    if (_refreshInFlight) {
      _refreshQueued = true;
      return;
    }
    _refreshInFlight = true;
    final started = manual ? DateTime.now() : null;
    if (manual) {
      _publish(
        state.copyWith(operation: GitOperation.refresh),
        recomputeRows: false,
      );
    }
    try {
      await _runRefresh();
    } finally {
      _refreshInFlight = false;
      if (started != null) {
        await _holdMinVisible(started);
        if (!isClosed && state.operation == GitOperation.refresh) {
          _publish(state.copyWith(operation: null), recomputeRows: false);
        }
      }
      if (_refreshQueued) {
        _refreshQueued = false;
        await refresh();
      }
    }
  }

  Future<void> _runRefresh() async {
    final dir = state.repoRoot;
    if (dir.isEmpty) {
      _publish(state.copyWith(status: GitRepoStatus.notARepository));
      return;
    }
    // Only flag loading on the very first fetch for this root; background polls
    // refresh in place so a warm panel never flashes a spinner.
    if (state.status == GitRepoStatus.notARepository &&
        !_treeExpansionInitialized) {
      _publish(state.copyWith(isLoading: true, clearError: true));
    } else if (state.errorMessage != null) {
      _publish(state.copyWith(clearError: true));
    }
    try {
      if (!await _service.isAvailable) {
        if (isClosed || state.repoRoot != dir) return;
        _publish(
          state.copyWith(
            gitAvailable: false,
            isLoading: false,
            status: GitRepoStatus.notARepository,
          ),
        );
        return;
      }
      final status = await _service.status(dir);
      if (isClosed || state.repoRoot != dir) return;
      // A folder that just became a repository (e.g. a submodule initialized
      // from the panel) re-seeds its default folder expansion, exactly like a
      // first load; the earlier empty status had nothing to expand.
      final becameRepository = !state.isRepository && status.isRepository;
      var expanded = state.expandedFolderPaths;
      if (!_treeExpansionInitialized || becameRepository) {
        expanded = gitChangesDefaultExpandedFolders([
          ...status.staged,
          ...status.unstaged,
        ]);
        _treeExpansionInitialized = true;
      }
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
        return;
      }
      _publish(next);
    } on GitException catch (e) {
      if (isClosed || state.repoRoot != dir) return;
      _publish(state.copyWith(isLoading: false, errorMessage: e.message));
    }
  }

  /// Lazily loads the branch list for the current repo (first call only, unless
  /// [force]). Called when the branch picker opens — the header only needs
  /// [GitRepoStatus.branch], which already comes from `refresh`. Concurrent
  /// calls share one in-flight load.
  Future<void> ensureBranches({bool force = false}) {
    final dir = state.repoRoot;
    if (dir.isEmpty || !state.status.isRepository) {
      return Future<void>.value();
    }
    if (_branchesLoaded && !force) return Future<void>.value();
    return _branchesInFlight ??= _loadBranches(
      dir,
    ).whenComplete(() => _branchesInFlight = null);
  }

  Future<void> _loadBranches(String dir) async {
    try {
      final branches = await _service.branches(dir);
      if (isClosed || state.repoRoot != dir) return;
      _branchesLoaded = true;
      _publish(state.copyWith(branches: branches));
    } on GitException catch (e) {
      if (isClosed || state.repoRoot != dir) return;
      _publish(state.copyWith(errorMessage: e.message));
    }
  }

  void setCommitMessage(String message) {
    if (message == state.commitMessage) return;
    _publish(state.copyWith(commitMessage: message), recomputeRows: false);
  }

  /// IDEA-style: checking amend fills the box with HEAD's message (saving the
  /// current draft); unchecking restores that draft.
  Future<void> setAmend(bool value) async {
    if (value == state.amend) return;
    if (!value) {
      _amendLoadGen++;
      final restored = _messageBeforeAmend ?? '';
      _messageBeforeAmend = null;
      _publish(
        state.copyWith(amend: false, commitMessage: restored),
        recomputeRows: false,
      );
      return;
    }
    if (!state.status.hasCommits) return;

    _messageBeforeAmend = state.commitMessage;
    _publish(state.copyWith(amend: true), recomputeRows: false);
    final dir = state.repoRoot;
    final gen = ++_amendLoadGen;
    try {
      final message = await _service.headCommitMessage(dir);
      if (isClosed ||
          state.repoRoot != dir ||
          gen != _amendLoadGen ||
          !state.amend) {
        return;
      }
      if (state.commitMessage != _messageBeforeAmend) return;
      _publish(state.copyWith(commitMessage: message), recomputeRows: false);
    } on GitException {
      // Keep the draft; amend stays on so the user can still rewrite HEAD.
    }
  }

  void toggleFolderExpanded(String folderPath) {
    final next = Set<String>.from(state.expandedFolderPaths);
    if (next.contains(folderPath)) {
      next.remove(folderPath);
    } else {
      next.add(folderPath);
    }
    _publish(state.copyWith(expandedFolderPaths: next));
  }

  void expandAllFolders() {
    final all = gitChangesAllFolderPaths([
      ...state.status.staged,
      ...state.status.unstaged,
    ]);
    if (all.isEmpty) return;
    _publish(state.copyWith(expandedFolderPaths: all));
  }

  void collapseAllFolders() {
    _publish(state.copyWith(expandedFolderPaths: const {}));
  }

  void toggleExpandAllFolders() {
    if (state.allChangeFoldersExpanded) {
      collapseAllFolders();
    } else {
      expandAllFolders();
    }
  }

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

  /// Initializes the current root as a repository, then reloads its status.
  Future<bool> initializeRepository() {
    final dir = state.repoRoot;
    if (dir.isEmpty) return Future<bool>.value(false);
    return _mutate(GitOperation.init, () => _service.init(dir));
  }

  /// Initializes the submodule at [relativePath] in the current root, then
  /// refreshes the parent status.
  Future<bool> initSubmodule(String relativePath) => _mutate(
    GitOperation.init,
    () => _service.initSubmodule(state.repoRoot, relativePath),
  );

  Future<void> discard(GitFileChange change) => _mutate(
    GitOperation.discard,
    () => _service.discardPath(
      state.repoRoot,
      change.path,
      untracked: change.kind == GitChangeKind.untracked,
    ),
  );

  Future<void> discardAll() =>
      _mutate(GitOperation.discard, () => _service.discardAll(state.repoRoot));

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

  /// Commits the staged index paths; in amend mode rewrites HEAD from the
  /// message and the index. No-op when the message is blank, or when the index
  /// has nothing staged outside amend mode.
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

  Future<bool> push() =>
      _mutate(GitOperation.push, () => _service.push(state.repoRoot));

  Future<bool> pull() =>
      _mutate(GitOperation.pull, () => _service.pull(state.repoRoot));

  Future<bool> fetchAll() =>
      _mutate(GitOperation.fetch, () => _service.fetchAll(state.repoRoot));

  Future<void> checkoutBranch(String name) async {
    if (await _mutate(
      GitOperation.checkout,
      () => _service.checkout(state.repoRoot, name),
    )) {
      onHeadChanged?.call(state.repoRoot);
      await ensureBranches(force: true);
    }
  }

  Future<void> createBranch(String name) async {
    if (await _mutate(
      GitOperation.branchCreate,
      () => _service.createBranch(state.repoRoot, name.trim()),
    )) {
      onHeadChanged?.call(state.repoRoot);
      await ensureBranches(force: true);
    }
  }

  /// Generates a commit message draft from the staged index diff via [setting].
  /// Fills [GitState.commitMessage]; never commits.
  Future<void> generateCommitMessage(AiFeatureSetting setting) async {
    final dir = state.repoRoot;
    if (dir.isEmpty ||
        state.status.staged.isEmpty ||
        state.generatingCommitMessage) {
      return;
    }
    _publish(state.copyWith(generatingCommitMessage: true, clearError: true));
    final started = DateTime.now();
    try {
      final diff = await _service.diffStagedPaths(
        dir,
        [for (final c in state.status.staged) c.path],
      );
      if (isClosed || state.repoRoot != dir) return;
      if (diff.trim().isEmpty) {
        await _holdMinVisible(started);
        if (isClosed) return;
        _publish(
          state.copyWith(generatingCommitMessage: false),
          recomputeRows: false,
        );
        return;
      }
      final result = await _headless.run(
        setting: setting,
        prompt: buildCommitMessagePrompt(diff),
        workingDirectory: dir,
      );
      if (isClosed || state.repoRoot != dir) return;
      await _holdMinVisible(started);
      if (isClosed || state.repoRoot != dir) return;
      _publish(
        state.copyWith(
          commitMessage: cleanCommitMessageOutput(result.text),
          generatingCommitMessage: false,
        ),
        recomputeRows: false,
      );
    } on GitException catch (e) {
      if (isClosed) return;
      await _holdMinVisible(started);
      if (isClosed) return;
      _publish(
        state.copyWith(generatingCommitMessage: false, errorMessage: e.message),
        recomputeRows: false,
      );
    } on HeadlessAiException catch (e) {
      if (isClosed) return;
      await _holdMinVisible(started);
      if (isClosed) return;
      _publish(
        state.copyWith(generatingCommitMessage: false, errorMessage: e.message),
        recomputeRows: false,
      );
    } on Object catch (e) {
      if (isClosed) return;
      await _holdMinVisible(started);
      if (isClosed) return;
      _publish(
        state.copyWith(
          generatingCommitMessage: false,
          errorMessage: e.toString(),
        ),
        recomputeRows: false,
      );
    }
  }

  /// Working tree vs HEAD for [relativePath]. When the path is untracked in
  /// the current status snapshot, uses `--no-index` for untracked paths.
  Future<String?> diffAgainstHead(
    String relativePath, {
    bool ignoreWhitespace = false,
    bool fullContext = false,
  }) async {
    try {
      final untracked = state.status.unstaged.any(
        (c) => c.path == relativePath && c.kind == GitChangeKind.untracked,
      );
      return await _service.diffAgainstHead(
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

  /// Runs [action] as [operation], then refreshes. Returns false (and sets an
  /// error) on failure. Guards against re-entrancy via [GitState.busy] and keeps
  /// the operation published for at least [minOperationVisible].
  Future<bool> _mutate(
    GitOperation operation,
    Future<void> Function() action,
  ) async {
    if (state.busy) return false;
    final started = DateTime.now();
    _publish(
      state.copyWith(operation: operation, clearError: true),
      recomputeRows: false,
    );
    try {
      await action();
      await refresh();
      await _holdMinVisible(started);
      if (isClosed) return false;
      _publish(state.copyWith(operation: null), recomputeRows: false);
      return true;
    } on GitException catch (e) {
      await _holdMinVisible(started);
      if (isClosed) return false;
      _publish(
        state.copyWith(operation: null, errorMessage: e.message),
        recomputeRows: false,
      );
      return false;
    }
  }
}
