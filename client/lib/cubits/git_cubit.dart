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
import '../services/git/git_changes_visible_rows.dart';
import '../services/git/git_service.dart';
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
    this.selectedPaths = const {},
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

  /// Paths included in the next commit (IDEA-style selection model: checkbox
  /// = include). Pure UI state, reconciled against the status on refresh.
  final Set<String> selectedPaths;
  final bool generatingCommitMessage;

  /// IDEA-style: when true the next commit amends HEAD instead of creating a
  /// new commit (see [GitCubit.commit]).
  final bool amend;

  /// Flattened staged/unstaged rows for the changes tree (recomputed in cubit).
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
    Set<String>? selectedPaths,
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
      selectedPaths: selectedPaths ?? this.selectedPaths,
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
    selectedPaths,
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
    this.onHeadChanged,
    this.minOperationVisible = const Duration(milliseconds: 300),
  }) : _service = service,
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

  /// Paths seen in the last status refresh. Used by [_reconcileSelectedPaths]
  /// to auto-check newly-appeared changes while preserving manual unchecks.
  Set<String> _knownChangedPaths = {};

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
        selectedPaths: next.selectedPaths,
      );
      published = next.copyWith(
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
    _knownChangedPaths = {};
    _publish(
      state.copyWith(
        repoRoot: path,
        operation: null,
        branches: const [],
        expandedFolderPaths: const {},
        selectedPaths: const {},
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
        return;
      }
      _publish(next);
    } on GitException catch (e) {
      if (isClosed || state.repoRoot != dir) return;
      _publish(state.copyWith(isLoading: false, errorMessage: e.message));
    }
  }

  /// Keeps manual selection across refreshes: drops paths that vanished,
  /// auto-checks newly-appeared tracked or index-staged changes (untracked
  /// worktree files stay unchecked, IDEA-style), preserves everything else.
  Set<String> _reconcileSelectedPaths(GitRepoStatus status) {
    final changedNow = <String>{
      for (final c in status.staged) c.path,
      for (final c in status.unstaged) c.path,
    };
    final autoCheckable = <String>{
      for (final c in status.staged) c.path,
      for (final c in status.unstaged)
        if (c.kind != GitChangeKind.untracked) c.path,
    };
    final next = <String>{
      ...state.selectedPaths.where(changedNow.contains),
      ...autoCheckable.difference(_knownChangedPaths),
    };
    _knownChangedPaths = changedNow;
    return next;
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

  /// Selection-model ops: these are pure UI state (no git), matching IDEA's
  /// "include in the next commit" checkboxes.
  Future<void> selectPath(String path) async {
    _publish(state.copyWith(selectedPaths: {...state.selectedPaths, path}));
  }

  Future<void> deselectPath(String path) async {
    final next = {...state.selectedPaths}..remove(path);
    _publish(state.copyWith(selectedPaths: next));
  }

  Future<void> selectFolder(
    String folderPath,
    GitChangesSection section,
  ) async {
    final changed = _changedPathsUnder(folderPath, section);
    _publish(
      state.copyWith(selectedPaths: {...state.selectedPaths, ...changed}),
    );
  }

  Future<void> deselectFolder(
    String folderPath,
    GitChangesSection section,
  ) async {
    final changed = _changedPathsUnder(folderPath, section);
    final next = {...state.selectedPaths}..removeAll(changed);
    _publish(state.copyWith(selectedPaths: next));
  }

  Future<void> selectAll(GitChangesSection section) async {
    _publish(
      state.copyWith(
        selectedPaths: {...state.selectedPaths, ..._sectionPaths(section)},
      ),
    );
  }

  Future<void> selectNone(GitChangesSection section) async {
    final next = {...state.selectedPaths}..removeAll(_sectionPaths(section));
    _publish(state.copyWith(selectedPaths: next));
  }

  /// All changed paths that belong to [section] (untracked ⇔ unversioned).
  Set<String> _sectionPaths(GitChangesSection section) => <String>{
    for (final c in mergeGitChangesByPath(
      staged: state.status.staged,
      unstaged: state.status.unstaged,
    ))
      if ((c.kind == GitChangeKind.untracked) ==
          (section == GitChangesSection.unversioned))
        c.path,
  };

  Set<String> _changedPathsUnder(
    String folderPath,
    GitChangesSection section,
  ) => <String>{
    for (final path in _sectionPaths(section))
      if (path == folderPath || path.startsWith('$folderPath/')) path,
  };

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
        for (final c in mergeGitChangesByPath(
          staged: state.status.staged,
          unstaged: state.status.unstaged,
        ))
          if (c.path == folderPath || c.path.startsWith('$folderPath/')) c,
      ],
    ),
  );

  /// Commits the selected paths; in amend mode rewrites HEAD from the message
  /// and selected paths. No-op when the message is blank, or when nothing is
  /// selected outside amend mode.
  Future<bool> commit() async {
    final message = state.commitMessage.trim();
    if (message.isEmpty) return false;
    if (state.amend) {
      if (!state.status.hasCommits) return false;
      final ok = await _mutate(
        GitOperation.commit,
        () => _service.commitAmend(
          state.repoRoot,
          message,
          state.selectedPaths.toList(),
        ),
      );
      if (ok) {
        _publish(state.copyWith(commitMessage: ''), recomputeRows: false);
      }
      return ok;
    }
    final paths = state.selectedPaths.toList();
    if (paths.isEmpty) return false;
    final ok = await _mutate(
      GitOperation.commit,
      () => _service.commitSelected(state.repoRoot, message, paths),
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

  /// Generates a commit message draft from the diff of the selected paths via
  /// [setting]. Fills [GitState.commitMessage]; never commits.
  Future<void> generateCommitMessage(AiFeatureSetting setting) async {
    final dir = state.repoRoot;
    if (dir.isEmpty ||
        state.selectedPaths.isEmpty ||
        state.generatingCommitMessage) {
      return;
    }
    _publish(state.copyWith(generatingCommitMessage: true, clearError: true));
    final started = DateTime.now();
    try {
      final diff = await _service.diffSelectedPaths(
        dir,
        state.selectedPaths.toList(),
        untrackedPaths: <String>{
          for (final c in state.status.unstaged)
            if (c.kind == GitChangeKind.untracked) c.path,
        },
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
