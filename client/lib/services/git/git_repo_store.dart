import 'dart:async';

import 'package:path/path.dart' as p;

import '../../cubits/git_cubit.dart';
import '../../cubits/git_graph_cubit.dart';
import '../ai_generation/headless_ai_service.dart';
import '../cli/agent_capability_catalog.dart';
import '../storage/app_paths.dart';
import '../storage/home_storage.dart';
import '../storage/runtime_context.dart';
import 'git_history_actions.dart';
import 'git_history_service.dart';
import 'git_service.dart';

/// App-level registry of long-lived [GitCubit]s, one per repository root and
/// storage target.
///
/// The source-control panel is rebuilt every time its tool tab is selected
/// (the tab switcher only mounts the active view). If each panel owned its own
/// cubit, every open would re-run `git status` from scratch and flash a spinner.
/// Instead the cubit lives here, outliving the panel: reopening a repo shows the
/// last-known status instantly while a background poll refreshes it in place —
/// the "status cache outlives the view" model orca uses.
///
/// A small LRU bound keeps memory flat across a long session; a workspace's
/// folders are always among the most-recently-used, so they are never evicted
/// while in view.
class GitRepoStore {
  GitRepoStore({
    GitCubit Function(String root, RuntimeContext workContext)? cubitFactory,
    GitGraphCubit Function(String root, RuntimeContext workContext)?
    graphCubitFactory,
    DateTime Function()? clock,
    int maxRetained = 8,
    HomeStorage? storage,
    HeadlessAiService? headlessAiService,
    required AgentCapabilityCatalog registry,
  }) : _injectedCubitFactory = cubitFactory,
       _injectedGraphFactory = graphCubitFactory,
       _now = clock ?? DateTime.now,
       _maxRetained = maxRetained,
       _storage = storage,
       _headlessAiService = headlessAiService,
       _registry = registry;

  final GitCubit Function(String root, RuntimeContext workContext)?
  _injectedCubitFactory;

  GitCubit _cubitFactory(String root, RuntimeContext workContext) {
    final injected = _injectedCubitFactory;
    if (injected != null) return injected(root, workContext);
    final service =
        GitService.debugOverrideFactory?.call() ??
        GitService.forContext(workContext);
    return GitCubit(
      service: service,
      storage: _storage ?? HomeStorage(workContext),
      filesystem: workContext.filesystem,
      headless: _headlessAiService,
      registry: _registry,
      onHeadChanged: notifyHeadChanged,
    )..setRepoRoot(root);
  }

  GitGraphCubit _defaultGraphFactory(String root, RuntimeContext workContext) {
    final history =
        GitHistoryService.debugOverrideFactory?.call() ??
        GitHistoryService.forContext(workContext);
    final git =
        GitService.debugOverrideFactory?.call() ??
        GitService.forContext(workContext);
    final actions =
        GitHistoryActions.debugOverrideFactory?.call() ??
        GitHistoryActions.forContext(workContext);
    return GitGraphCubit(
      history: history,
      git: git,
      actions: actions,
      onHeadChanged: notifyHeadChanged,
    );
  }

  final GitGraphCubit Function(String root, RuntimeContext workContext)?
  _injectedGraphFactory;
  final int _maxRetained;
  final DateTime Function() _now;
  final HomeStorage? _storage;
  final HeadlessAiService? _headlessAiService;
  final AgentCapabilityCatalog _registry;

  final _headChanged = StreamController<String>.broadcast(sync: true);

  /// HEAD-branch mutation notifications (repoRoot), e.g. git panel / graph
  /// checkouts. Worktree loading subscribes to keep branch labels fresh.
  Stream<String> get headChanged => _headChanged.stream;

  void notifyHeadChanged(String repoRoot) {
    final root = repoRoot.trim();
    if (root.isEmpty) return;
    _headChanged.add(root);
  }

  /// Normalized `targetId:root` → cubit. Insertion order is the LRU order.
  final Map<String, GitCubit> _cubits = <String, GitCubit>{};

  /// Same keying as [_cubits]; independent LRU so graph panels never evict
  /// status cubits (and vice versa).
  final Map<String, GitGraphCubit> _graphCubits = <String, GitGraphCubit>{};

  static String _cacheKey(String root, RuntimeContext workContext) {
    final normalized = p.Context(style: p.Style.posix).normalize(root);
    return '${workContext.target.id}:$normalized';
  }

  /// Returns the retained cubit for [root] on [workContext], creating (and
  /// warming) it on first access.
  GitCubit cubitFor(String root, {required RuntimeContext workContext}) {
    final key = _cacheKey(root, workContext);
    final existing = _cubits.remove(key);
    // 已被外部路径（如 BlocProvider）关闭的保留实例必须弃用，否则面板拿到
    // closed cubit 后任何 emit 都会抛 StateError。
    if (existing != null && !existing.isClosed) {
      _cubits[key] = existing;
      return existing;
    }
    final cubit = _cubitFactory(
      AppPaths.pathContextForDataRoot(root).normalize(root),
      workContext,
    );
    _cubits[key] = cubit;
    // 新建的 cubit 可能尚未被任何 chip/body 挂 pin；排除它本身，避免刚建好
    // 就被同一轮淘汰关闭（父 root + >= maxRetained 个变更子模块时会触发）。
    _evict(exceptKey: key);
    return cubit;
  }

  /// Returns the retained graph cubit for [root] on [workContext], creating it
  /// on first access and warming it asynchronously.
  GitGraphCubit graphCubitFor(
    String root, {
    required RuntimeContext workContext,
  }) {
    final key = _cacheKey(root, workContext);
    final existing = _graphCubits.remove(key);
    // 已被外部路径（如 BlocProvider）关闭的保留实例必须弃用，否则面板拿到
    // closed cubit 后任何 emit 都会抛 StateError。
    if (existing != null && !existing.isClosed) {
      _graphCubits[key] = existing;
      return existing;
    }
    final cubit = (_injectedGraphFactory ?? _defaultGraphFactory)(
      AppPaths.pathContextForDataRoot(root).normalize(root),
      workContext,
    );
    unawaited(cubit.setRepoRoot(root));
    _graphCubits[key] = cubit;
    _evict();
    return cubit;
  }

  /// Triggers a coalesced refresh for every [roots] entry on [workContext].
  ///
  /// [activeRoot] is the repo the source-control panel is currently showing
  /// (fallback: first root). It refreshes at full cadence; the other roots of
  /// a multi-project workspace refresh at most once per
  /// [backgroundRefreshInterval] — they only keep their status cache warm
  /// (the panel's repo selector refreshes manually on switch-back), so an
  /// agent editing project A doesn't run `git status` on projects B/C for
  /// every watcher burst / poll tick.
  ///
  /// Changed submodules follow the same split: when [activeRoot] names a
  /// submodule outside [roots] it is fast-pathed every call, and every other
  /// changed submodule refreshes on the background interval to keep its chip
  /// count warm without a process storm.
  void refreshAll(
    Iterable<String> roots, {
    required RuntimeContext workContext,
    String? activeRoot,
  }) {
    final nonEmpty = roots.where((r) => r.isNotEmpty).toList(growable: false);
    if (nonEmpty.isEmpty) return;
    final selected = activeRoot?.trim();
    final active = selected != null && nonEmpty.contains(selected)
        ? selected
        : nonEmpty.first;
    final key = workContext.target.id;
    final now = _now();
    final last = _lastBackgroundRefreshAt[key];
    final backgroundDue =
        last == null || now.difference(last) >= backgroundRefreshInterval;
    for (final root in nonEmpty) {
      final cubit = cubitFor(root, workContext: workContext);
      if (root == active || backgroundDue) {
        cubit.refresh();
      }
      for (final subRoot in _changedSubmoduleRoots(cubit)) {
        if (subRoot == selected) continue;
        if (backgroundDue) {
          cubitFor(subRoot, workContext: workContext).refresh();
        }
      }
    }
    if (selected != null &&
        selected.isNotEmpty &&
        !nonEmpty.contains(selected) &&
        _isDescendantOfAnyRoot(selected, nonEmpty)) {
      cubitFor(selected, workContext: workContext).refresh();
    }
    if (backgroundDue) _lastBackgroundRefreshAt[key] = now;
    // 面板可能刚移除了某些子模块 chip，对应的 cubit 已不再被 pin；这里统一
    // 淘汰一次，把超出上限且无人展示的 cubit 及时关掉（此时 pin 状态是准确的）。
    _evict();
  }

  /// True when [path] sits inside one of [roots]. A selected submodule always
  /// does; a removed sibling root (stale selection) does not, so the fast path
  /// never runs `git status` on a path outside the workspace.
  bool _isDescendantOfAnyRoot(String path, List<String> roots) {
    for (final root in roots) {
      final pathContext = AppPaths.pathContextForDataRoot(root);
      if (pathContext.isWithin(
        pathContext.normalize(root),
        pathContext.normalize(path),
      )) {
        return true;
      }
    }
    return false;
  }

  /// Absolute roots of every changed submodule recorded in [parent]'s current
  /// status. `git status --porcelain=v2` already lists changed submodules, so
  /// this needs no extra discovery command.
  Iterable<String> _changedSubmoduleRoots(GitCubit parent) sync* {
    if (parent.isClosed) return;
    final root = parent.state.repoRoot;
    if (root.isEmpty) return;
    final pathContext = AppPaths.pathContextForDataRoot(root);
    final seen = <String>{};
    for (final change in [
      ...parent.state.status.staged,
      ...parent.state.status.unstaged,
    ]) {
      if (!change.isSubmodule) continue;
      final subRoot = pathContext.normalize(
        pathContext.join(root, change.path),
      );
      if (seen.add(subRoot)) yield subRoot;
    }
  }

  /// 非选中 root 的降频刷新间隔。
  static const Duration backgroundRefreshInterval = Duration(seconds: 30);

  /// targetId → 上次降频批量刷新的时间。
  final Map<String, DateTime> _lastBackgroundRefreshAt = {};

  /// Refreshes the graph cubits for every [roots] entry on [workContext], so
  /// open graph panes track poll-driven status updates.
  ///
  /// Only cubits with a mounted pane ([GitGraphCubit.hasActiveListeners]) are
  /// refreshed — a graph refresh costs ~5 subprocesses (graph rows, status,
  /// branches, tags, stashes), so the poll must not warm graphs nobody is
  /// viewing. Panes create + warm their cubit via [graphCubitFor] on mount.
  void refreshGraphs(
    Iterable<String> roots, {
    required RuntimeContext workContext,
  }) {
    for (final root in roots) {
      if (root.isEmpty) continue;
      final cubit = _graphCubits[_cacheKey(root, workContext)];
      if (cubit == null || cubit.isClosed || !cubit.hasActiveListeners) {
        continue;
      }
      unawaited(cubit.refresh());
    }
  }

  void _evict({String? exceptKey}) {
    while (_cubits.length > _maxRetained) {
      final oldestKey = _oldestEvictableStatusKey(exceptKey: exceptKey);
      if (oldestKey == null) break;
      _cubits.remove(oldestKey)?.close();
    }
    while (_graphCubits.length > _maxRetained) {
      final oldestEvictable = _oldestEvictableGraphKey();
      // 全部图 cubit 都有监听者（面板挂载中）时暂停淘汰，避免关闭在用面板。
      if (oldestEvictable == null) break;
      _graphCubits.remove(oldestEvictable)?.close();
    }
  }

  /// LRU 序里第一个没有监听者的状态 cubit key；全被占用时返回 null。
  ///
  /// [exceptKey] 是刚创建、尚未被 pin 的 cubit，跳过它以免同一轮淘汰把新实例
  /// 立刻关掉。若剩余 cubit 全被 pin（没有可淘汰项）则返回 null，允许临时超出
  /// [maxRetained]，而不是关闭正在展示的 cubit。
  String? _oldestEvictableStatusKey({String? exceptKey}) {
    for (final entry in _cubits.entries) {
      if (entry.key == exceptKey) continue;
      if (!entry.value.hasActiveListeners) return entry.key;
    }
    return null;
  }

  /// LRU 序里第一个没有监听者的图 cubit key；全被占用时返回 null。
  String? _oldestEvictableGraphKey() {
    for (final key in _graphCubits.keys) {
      if (!_graphCubits[key]!.hasActiveListeners) return key;
    }
    return null;
  }

  void dispose() {
    for (final cubit in _cubits.values) {
      cubit.close();
    }
    for (final cubit in _graphCubits.values) {
      cubit.close();
    }
    _cubits.clear();
    _graphCubits.clear();
    _headChanged.close();
  }
}
