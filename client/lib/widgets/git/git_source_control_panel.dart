import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';
import '../app_toast/app_toast.dart';

import '../../cubits/ai_feature_settings_cubit.dart';
import '../../cubits/cli_presets_cubit.dart';
import '../../cubits/git_cubit.dart';
import '../../cubits/app_provider_cubit.dart';
import '../../models/ai_feature_setting.dart';
import '../../models/diff_identity.dart';
import '../../pages/git_graph/open_git_graph.dart';
import '../../services/ai_generation/ai_feature_setting_resolver.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/git_operation.dart';
import '../../models/git_status.dart';
import '../../services/git/git_repo_store.dart';
import '../../services/storage/app_paths.dart';
import '../../services/storage/runtime_context.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import '../../services/workspace/workspace_tools_scope.dart';
import '../../widgets/right_tools/right_tools_lifecycle.dart';
import 'git_changes_tree_list.dart';
import 'git_operation_activity.dart';

/// VSCode-style "Source Control" panel for the editor workbench left rail.
///
/// A pure view over [GitRepoStore]: the per-root [GitCubit]s live in the store
/// (app-level), so reopening this tab paints the last-known status instantly
/// while [RightToolsPanel]'s poller keeps it fresh. The panel never spawns git
/// itself — switching to it is free.
///
/// Multi-folder workspaces: when more than one [roots] folder is mounted, a
/// repo selector switches which folder's source control is shown (each folder
/// may be its own git repository). A single folder shows it directly.
class GitSourceControlPanel extends StatefulWidget {
  const GitSourceControlPanel({
    required this.roots,
    required this.workContext,
    required this.workspaceId,
    this.treeIndentGuidesVisible = true,
    this.horizontalScrollEnabled = true,
    super.key,
  });

  /// Workspace folders (first = primary). Each may be an independent git repo.
  final List<String> roots;

  /// Work-plane context for git commands (ssh/wsl/local).
  final RuntimeContext workContext;

  final String workspaceId;
  final bool treeIndentGuidesVisible;
  final bool horizontalScrollEnabled;

  @override
  State<GitSourceControlPanel> createState() => _GitSourceControlPanelState();
}

class _GitSourceControlPanelState extends State<GitSourceControlPanel> {
  String? _selectedRoot;

  /// Relative path of the submodule shown inside [_activeRoot], or null for the
  /// workspace root itself.
  String? _selectedSubmodule;

  /// Lifecycle host 的选择上报通道；宿主缺席（如单测直挂面板）时为 null。
  RightToolsLifecycleData? _lifecycle;

  /// Non-empty workspace folders, primary first.
  List<String> get _roots =>
      widget.roots.where((p) => p.isNotEmpty).toList(growable: false);

  String get _activeRoot {
    final roots = _roots;
    if (roots.isEmpty) return '';
    final selected = _selectedRoot;
    if (selected != null && roots.contains(selected)) return selected;
    return roots.first;
  }

  GitRepoStore get _store => context.read<GitRepoStore>();

  RuntimeContext get _workContext => widget.workContext;

  GitCubit _cubitFor(String root) =>
      _store.cubitFor(root, workContext: _workContext);

  String _submoduleRoot(String parentRoot, String relativePath) {
    final pathContext = AppPaths.pathContextForDataRoot(parentRoot);
    return pathContext.normalize(pathContext.join(parentRoot, relativePath));
  }

  static List<String> _submodulePaths(GitRepoStatus status) {
    final seen = <String>{};
    final paths = <String>[];
    for (final change in [...status.staged, ...status.unstaged]) {
      if (change.isSubmodule && seen.add(change.path)) paths.add(change.path);
    }
    return paths;
  }

  static bool _parentPointerChanged(
    GitRepoStatus status,
    String submodulePath,
  ) {
    for (final change in [...status.staged, ...status.unstaged]) {
      if (change.isSubmodule && change.path == submodulePath) {
        return change.submoduleCommitChanged;
      }
    }
    return false;
  }

  void _reportRoot(String? submodule) {
    final active = _activeRoot;
    if (active.isEmpty) return;
    _lifecycle?.selectedGitRoot.value = submodule == null
        ? active
        : _submoduleRoot(active, submodule);
  }

  void _selectRoot(String root) {
    setState(() {
      _selectedRoot = root;
      _selectedSubmodule = null;
    });
    unawaited(_cubitFor(root).refresh(manual: true));
    _reportRoot(null);
  }

  void _selectSubmodule(String relativePath) {
    setState(() => _selectedSubmodule = relativePath);
    unawaited(
      _cubitFor(
        _submoduleRoot(_activeRoot, relativePath),
      ).refresh(manual: true),
    );
    _reportRoot(relativePath);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lifecycle = RightToolsLifecycle.maybeOf(context);
  }

  @override
  void didUpdateWidget(covariant GitSourceControlPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.roots != oldWidget.roots) {
      _selectedSubmodule = null;
      _reportRoot(null);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final active = _activeRoot;
      if (active.isNotEmpty) _cubitFor(active).refresh();
      _reportRoot(null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final roots = _roots;
    if (roots.isEmpty) {
      return _GitCenteredHint(
        icon: Icons.source_outlined,
        text: context.l10n.git.notARepository,
      );
    }
    final activeRoot = _activeRoot;
    final parentCubit = _cubitFor(activeRoot);
    return _CubitPin(
      cubit: parentCubit,
      child: BlocProvider.value(
        value: parentCubit,
        child: BlocListener<GitCubit, GitState>(
          listenWhen: (prev, next) => prev.status != next.status,
          listener: (context, state) {
            final selected = _selectedSubmodule;
            if (selected == null) return;
            if (_submodulePaths(state.status).contains(selected)) return;
            setState(() => _selectedSubmodule = null);
            _reportRoot(null);
          },
          child: BlocSelector<GitCubit, GitState, List<String>>(
            selector: (state) => _submodulePaths(state.status),
            builder: (context, submodules) {
              final submodule =
                  _selectedSubmodule != null &&
                      submodules.contains(_selectedSubmodule)
                  ? _selectedSubmodule
                  : null;
              final bodyCubit = submodule == null
                  ? parentCubit
                  : _cubitFor(_submoduleRoot(activeRoot, submodule));
              final body = _GitRepoBody(
                key: ValueKey('git-repo:$activeRoot:${submodule ?? ''}'),
                cubit: bodyCubit,
                workContext: _workContext,
                workspaceId: widget.workspaceId,
                treeIndentGuidesVisible: widget.treeIndentGuidesVisible,
                horizontalScrollEnabled: widget.horizontalScrollEnabled,
                isSubmodule: submodule != null,
                parentRoot: activeRoot,
                submoduleRelativePath: submodule,
                parentPointerChanged:
                    submodule != null &&
                    _parentPointerChanged(parentCubit.state.status, submodule),
                onOpenSubmodule: _selectSubmodule,
                onInitializeSubmodule: submodule == null
                    ? null
                    : () async {
                        final ok = await parentCubit.initSubmodule(submodule);
                        if (!ok) return;
                        await _cubitFor(
                          _submoduleRoot(activeRoot, submodule),
                        ).refresh(manual: true);
                      },
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (roots.length > 1)
                    _RepoSelector(
                      cubitFor: _cubitFor,
                      roots: roots,
                      selected: activeRoot,
                      onSelect: _selectRoot,
                    ),
                  if (submodules.isNotEmpty)
                    _SubmoduleSelector(
                      parentRoot: activeRoot,
                      paths: submodules,
                      selected: submodule,
                      cubitFor: (relativePath) =>
                          _cubitFor(_submoduleRoot(activeRoot, relativePath)),
                      onSelect: _selectSubmodule,
                    ),
                  Expanded(child: body),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _RepoSelector extends StatelessWidget {
  const _RepoSelector({
    required this.cubitFor,
    required this.roots,
    required this.selected,
    required this.onSelect,
  });

  final GitCubit Function(String root) cubitFor;
  final List<String> roots;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 6,
          children: [
            for (final root in roots)
              _RepoChip(
                cubit: cubitFor(root),
                root: root,
                selected: root == selected,
                onTap: () => onSelect(root),
              ),
          ],
        ),
      ),
    );
  }
}

class _RepoChip extends StatelessWidget {
  const _RepoChip({
    required this.cubit,
    required this.root,
    required this.selected,
    required this.onTap,
  });

  final GitCubit cubit;
  final String root;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pathCtx = AppPaths.pathContextForDataRoot(root);
    final name = pathCtx.basename(root).isEmpty ? root : pathCtx.basename(root);
    return _CubitPin(
      cubit: cubit,
      child: BlocProvider.value(
        value: cubit,
        child: BlocSelector<GitCubit, GitState, int>(
          selector: (state) => state.status.isRepository
              ? state.status.staged.length + state.status.unstaged.length
              : 0,
          builder: (context, count) => Tooltip(
            message: root,
            child: TpHover(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              backgroundColor: selected
                  ? cs.surfaceContainerHigh
                  : Colors.transparent,
              hoverColor: selected
                  ? cs.surfaceContainerHigh
                  : cs.onSurface.withValues(alpha: 0.05),
              border: Border.all(
                color: selected
                    ? cs.outlineVariant.withValues(alpha: 0.7)
                    : cs.outlineVariant.withValues(alpha: 0.5),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: TpTextStyles.of(context).smColored(
                        selected ? cs.onSurface : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 6),
                    _DirtyBadge(count: count, selected: selected),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DirtyBadge extends StatelessWidget {
  const _DirtyBadge({required this.count, required this.selected});

  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: selected
            ? cs.onSurface.withValues(alpha: 0.12)
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        '$count',
        style: TpTextStyles.of(
          context,
        ).xsSemiboldColored(selected ? cs.onSurface : cs.onSurfaceVariant),
      ),
    );
  }
}

class _SubmoduleSelector extends StatefulWidget {
  const _SubmoduleSelector({
    required this.parentRoot,
    required this.paths,
    required this.selected,
    required this.cubitFor,
    required this.onSelect,
  });

  final String parentRoot;
  final List<String> paths;
  final String? selected;
  final GitCubit Function(String relativePath) cubitFor;
  final ValueChanged<String> onSelect;

  @override
  State<_SubmoduleSelector> createState() => _SubmoduleSelectorState();
}

class _SubmoduleSelectorState extends State<_SubmoduleSelector> {
  /// 已创建的 cubit，按相对路径索引。
  final Map<String, GitCubit> _cubits = <String, GitCubit>{};

  /// 每个 cubit 的 pin token（空回调），用于 add/removeListener。
  final Map<String, void Function()> _pins = <String, void Function()>{};

  /// 当前 pin 对应的父 root；变化时全部重绑（子模块绝对路径随之改变）。
  String? _parentRoot;

  @override
  void initState() {
    super.initState();
    _parentRoot = widget.parentRoot;
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SubmoduleSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    for (final path in _pins.keys.toList()) {
      _unpin(path);
    }
    super.dispose();
  }

  /// 让 [_cubits]/[_pins] 与 [widget.paths] 对齐：移除消失的路径、为新路径
  /// 创建并 pin cubit；父 root 变化时先全部解绑再重建。
  ///
  /// 在 initState/didUpdateWidget（build 之前）调用，保证每个 chip 的 cubit 在
  /// 下一个 cubit 创建前就已 pin，避免 LRU 在构建期间关闭正在展示的 cubit。
  void _sync() {
    if (widget.parentRoot != _parentRoot) {
      _parentRoot = widget.parentRoot;
      for (final path in _pins.keys.toList()) {
        _unpin(path);
      }
    }
    final paths = widget.paths.toSet();
    for (final path in _pins.keys.toList()) {
      if (!paths.contains(path)) _unpin(path);
    }
    for (final path in widget.paths) {
      if (_pins.containsKey(path)) continue;
      final cubit = widget.cubitFor(path);
      void listener() {}
      cubit.addListener(listener);
      _cubits[path] = cubit;
      _pins[path] = listener;
    }
  }

  void _unpin(String path) {
    final listener = _pins.remove(path);
    final cubit = _cubits.remove(path);
    if (listener != null) cubit?.removeListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final pathContext = AppPaths.pathContextForDataRoot(widget.parentRoot);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.git.submodules,
            style: TpTextStyles.of(
              context,
            ).xsColored(Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                for (final path in widget.paths)
                  _SubmoduleChip(
                    path: path,
                    name: pathContext.basename(path),
                    cubit: _cubits[path]!,
                    selected: path == widget.selected,
                    onTap: () => widget.onSelect(path),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SubmoduleChip extends StatelessWidget {
  const _SubmoduleChip({
    required this.path,
    required this.name,
    required this.cubit,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final String name;
  final GitCubit cubit;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return BlocProvider.value(
      value: cubit,
      child: BlocSelector<GitCubit, GitState, int>(
        selector: (state) {
          // -1 = 尚未加载，显示脏点；加载后按实际变更数渲染。
          if (state.isLoading) return -1;
          final status = state.status;
          return status.isRepository
              ? status.staged.length + status.unstaged.length
              : 0;
        },
        builder: (context, count) {
          return Tooltip(
            key: ValueKey('git-submodule-chip:$path'),
            message: name,
            child: TpHover(
              onTap: onTap,
              borderRadius: BorderRadius.circular(8),
              backgroundColor: selected
                  ? cs.surfaceContainerHigh
                  : Colors.transparent,
              hoverColor: selected
                  ? cs.surfaceContainerHigh
                  : cs.onSurface.withValues(alpha: 0.05),
              border: Border.all(
                color: selected
                    ? cs.outlineVariant.withValues(alpha: 0.7)
                    : cs.outlineVariant.withValues(alpha: 0.5),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 5,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_tree_outlined,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: TpTextStyles.of(context).smColored(
                        selected ? cs.onSurface : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(width: 6),
                    _DirtyBadge(count: count, selected: selected),
                  ] else if (count < 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      key: ValueKey('git-submodule-dot:$path'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Pins [cubit] while [child] is mounted so [GitRepoStore] cannot evict it.
class _CubitPin extends StatefulWidget {
  const _CubitPin({required this.cubit, required this.child});

  final GitCubit cubit;
  final Widget child;

  @override
  State<_CubitPin> createState() => _CubitPinState();
}

class _CubitPinState extends State<_CubitPin> {
  void _listener() {}

  @override
  void initState() {
    super.initState();
    widget.cubit.addListener(_listener);
  }

  @override
  void didUpdateWidget(covariant _CubitPin oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      oldWidget.cubit.removeListener(_listener);
      widget.cubit.addListener(_listener);
    }
  }

  @override
  void dispose() {
    widget.cubit.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _GitRepoBody extends StatefulWidget {
  const _GitRepoBody({
    required this.cubit,
    required this.workContext,
    required this.workspaceId,
    required this.treeIndentGuidesVisible,
    this.horizontalScrollEnabled = true,
    this.isSubmodule = false,
    this.parentRoot,
    this.submoduleRelativePath,
    this.parentPointerChanged = false,
    this.onOpenSubmodule,
    this.onInitializeSubmodule,
    super.key,
  });

  final GitCubit cubit;
  final RuntimeContext workContext;
  final String workspaceId;
  final bool treeIndentGuidesVisible;
  final bool horizontalScrollEnabled;
  final bool isSubmodule;
  final String? parentRoot;
  final String? submoduleRelativePath;
  final bool parentPointerChanged;
  final ValueChanged<String>? onOpenSubmodule;
  final Future<void> Function()? onInitializeSubmodule;

  @override
  State<_GitRepoBody> createState() => _GitRepoBodyState();
}

class _GitRepoBodyState extends State<_GitRepoBody> {
  GitCubit get _cubit => widget.cubit;

  final _commitController = TextEditingController();
  final _changesScrollController = ScrollController();
  var _changesListReady = false;
  var _initializingSubmodule = false;

  /// Currently selected change (section-aware), or null when nothing is
  /// selected. Enables "Discard Selected Change" in the toolbar.
  GitChangeSelection? _selection;

  void _pinListener() {}

  @override
  void initState() {
    super.initState();
    _cubit.addListener(_pinListener);
    _commitController.text = _cubit.state.commitMessage;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _changesListReady = true);
    });
  }

  @override
  void didUpdateWidget(covariant _GitRepoBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cubit != widget.cubit) {
      oldWidget.cubit.removeListener(_pinListener);
      widget.cubit.addListener(_pinListener);
    }
  }

  @override
  void dispose() {
    _cubit.removeListener(_pinListener);
    _commitController.dispose();
    _changesScrollController.dispose();
    super.dispose();
  }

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
    Future<String?> load(bool ignoreWhitespace, bool fullContext) =>
        switch (mode) {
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

  String _absoluteChangePath(GitFileChange change) {
    return widget.workContext.filesystem.pathContext.join(
      _cubit.state.repoRoot,
      change.path,
    );
  }

  void _openFile(GitFileChange change) {
    if (change.isSubmodule) {
      widget.onOpenSubmodule?.call(change.path);
      return;
    }
    final absolutePath = _absoluteChangePath(change);
    unawaited(
      context.read<WorkbenchEditorOpener>().openFile(
        widget.workspaceId,
        absolutePath,
        fs: widget.workContext.filesystem,
      ),
    );
  }

  Future<void> _confirmDiscard(GitFileChange change) async {
    if (change.isSubmodule) {
      AppToast.show(
        context,
        message: context.l10n.git.discardSubmoduleHint,
        variant: TpToastVariant.error,
      );
      return;
    }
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
              title: l10n.git.discardConfirmTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.git.discardConfirmBody(path: change.path)),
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
    if (ok == true) {
      await _cubit.discard(change);
    }
  }

  Future<void> _confirmDiscardAll() async {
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
              title: l10n.git.discardAllConfirmTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.git.discardAllConfirmBody),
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
    if (ok == true) {
      await _cubit.discardAll();
    }
  }

  Future<bool> _confirmAmend() async {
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
              title: l10n.git.amendConfirmTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.git.amendConfirmMessage),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(l10n.confirm),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return ok ?? false;
  }

  Future<void> _discardSelected(GitChangeSelection selection) async {
    if (selection.section == GitChangesSection.staged) return;
    await _confirmDiscard(selection.change);
  }

  /// Clears [_selection] when its change is no longer in its section, so
  /// "Discard Selected Change" never stays enabled for a vanished path.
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

  Set<String> _changePaths(GitRepoStatus status) => {
    for (final c in status.staged) c.path,
    for (final c in status.unstaged) c.path,
  };

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: _cubit,
      child: BlocConsumer<GitCubit, GitState>(
        listenWhen: (prev, next) =>
            (prev.errorMessage != next.errorMessage &&
                next.errorMessage != null) ||
            prev.commitMessage != next.commitMessage ||
            !const SetEquality<String>().equals(
              _changePaths(prev.status),
              _changePaths(next.status),
            ),
        listener: (context, state) {
          if (state.errorMessage != null) {
            AppToast.show(
              context,
              message: context.l10n.git.error(
                message: state.errorMessage ?? '',
              ),
              variant: TpToastVariant.error,
            );
          }
          if (_commitController.text != state.commitMessage) {
            _commitController.text = state.commitMessage;
          }
          _syncSelection();
        },
        buildWhen: (prev, next) =>
            prev.gitAvailable != next.gitAvailable ||
            prev.isRepository != next.isRepository ||
            prev.isLoading != next.isLoading ||
            prev.operation != next.operation,
        builder: (context, state) => _buildShell(context, state),
      ),
    );
  }

  Widget _buildShell(BuildContext context, GitState state) {
    final l10n = context.l10n;

    if (!state.gitAvailable) {
      return _GitCenteredHint(
        icon: Icons.error_outline,
        text: l10n.git.notInstalled,
      );
    }
    if (!state.isRepository) {
      if (state.isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (widget.isSubmodule) {
        return _GitCenteredHint(
          icon: Icons.account_tree_outlined,
          text: l10n.git.submoduleUninitialized,
          action: widget.onInitializeSubmodule == null
              ? null
              : TextButton.icon(
                  onPressed: _initializingSubmodule
                      ? null
                      : () async {
                          setState(() => _initializingSubmodule = true);
                          try {
                            await widget.onInitializeSubmodule!();
                          } finally {
                            if (mounted) {
                              setState(() => _initializingSubmodule = false);
                            }
                          }
                        },
                  icon: _initializingSubmodule
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined),
                  label: Text(l10n.git.initializeSubmodule),
                ),
        );
      }
      return _GitCenteredHint(
        icon: Icons.source_outlined,
        text: l10n.git.notARepository,
        action: TextButton.icon(
          onPressed: state.busy
              ? null
              : () => unawaited(_cubit.initializeRepository()),
          icon: state.operation == GitOperation.init
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.create_new_folder_outlined),
          label: Text(l10n.git.initializeRepository),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BlocSelector<
            GitCubit,
            GitState,
            (
              String,
              int,
              int,
              GitOperation?,
              bool,
              bool,
              bool,
              bool,
              bool,
              bool,
            )
          >(
            selector: (state) => (
              state.status.branch ?? 'HEAD',
              state.status.ahead,
              state.status.behind,
              state.operation,
              state.isLoading,
              state.allChangeFoldersExpanded,
              state.generatingCommitMessage,
              state.status.staged.isNotEmpty,
              state.amend,
              state.status.hasCommits,
            ),
            builder: (context, header) {
              final (
                branch,
                ahead,
                behind,
                operation,
                loading,
                allExpanded,
                generating,
                hasSelection,
                amend,
                hasCommits,
              ) = header;
              final busy = operation != null || loading;
              return _Header(
                branch: branch,
                ahead: ahead,
                behind: behind,
                operation: operation,
                loading: loading,
                allFoldersExpanded: allExpanded,
                amend: amend,
                canAmend: hasCommits && !busy,
                onAmend: _cubit.setAmend,
                generating: generating,
                canGenerate: hasSelection && !busy && !generating,
                onGenerate: () async {
                  final stored = context
                      .read<AiFeatureSettingsCubit>()
                      .state
                      .settingFor(AiFeatureId.commitMessage);
                  final appProviders = context.read<AppProviderCubit>().state;
                  final registry = AgentCatalogScope.of(context);
                  final presets = context.read<CliPresetsCubit>().state.presets;
                  if (!aiFeatureIsConfigured(
                    stored: stored,
                    registry: registry,
                    appProviders: appProviders,
                    globalPresets: presets,
                  )) {
                    AppToast.show(
                      context,
                      message: l10n.git.generateCommitMessageNoProvider,
                      variant: TpToastVariant.error,
                    );
                    return;
                  }
                  final setting = resolveAiFeatureSetting(
                    stored: stored,
                    appProviders: appProviders,
                    registry: registry,
                    globalPresets: presets,
                  );
                  await runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.generatingCommitMessage,
                    doneMessage: l10n.git.generatingCommitMessage,
                    showSuccessToast: false,
                    body: () async {
                      await _cubit.generateCommitMessage(setting);
                      return true;
                    },
                  );
                },
                onRefresh: () => unawaited(
                  runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.refreshing,
                    doneMessage: l10n.git.refreshing,
                    showSuccessToast: false,
                    body: () async {
                      await _cubit.refresh(manual: true);
                      return true;
                    },
                  ),
                ),
                onFetch: () => unawaited(
                  runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.fetching,
                    doneMessage: l10n.git.fetchDone,
                    body: _cubit.fetchAll,
                  ),
                ),
                onPush: () => unawaited(
                  runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.pushing,
                    doneMessage: l10n.git.pushDone,
                    body: _cubit.push,
                  ),
                ),
                onPull: () => unawaited(
                  runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.pulling,
                    doneMessage: l10n.git.pullDone,
                    body: _cubit.pull,
                  ),
                ),
                onToggleExpandAll: _cubit.toggleExpandAllFolders,
                onOpenGraph: () => openGitGraphTab(
                  context,
                  workspaceId: widget.workspaceId,
                  repoRoot: _cubit.state.repoRoot,
                ),
                onDiscardSelected: _selection == null
                    ? null
                    : () => unawaited(_discardSelected(_selection!)),
                onDiscardAll: () => unawaited(_confirmDiscardAll()),
              );
            },
          ),
          const SizedBox(height: 10),
          BlocSelector<
            GitCubit,
            GitState,
            (bool, GitOperation?, bool, String, bool, bool)
          >(
            selector: (state) => (
              state.status.staged.isNotEmpty,
              state.operation,
              state.generatingCommitMessage,
              state.status.branch ?? 'HEAD',
              state.status.hasCommits,
              state.amend,
            ),
            builder: (context, commit) {
              final (
                hasSelection,
                operation,
                generating,
                branch,
                hasCommits,
                amend,
              ) = commit;
              final busy = operation != null;
              return _CommitBox(
                controller: _commitController,
                hint: l10n.git.commitMessageHint(branch: branch),
                canCommit:
                    (amend ? (hasCommits && !busy) : (hasSelection && !busy)) &&
                    !generating,
                amend: amend,
                committing: operation == GitOperation.commit,
                generating: generating,
                generatingHint: l10n.git.generatingCommitMessage,
                onChanged: _cubit.setCommitMessage,
                onCommit: () async {
                  if (_cubit.state.amend) {
                    if (!await _confirmAmend()) return;
                  }
                  if (!context.mounted) return;
                  final ok = await runGitOperation(
                    context,
                    workspaceId: widget.workspaceId,
                    repoRoot: _cubit.state.repoRoot,
                    title: l10n.git.committing,
                    doneMessage: l10n.git.committing,
                    showSuccessToast: false,
                    body: _cubit.commit,
                  );
                  if (ok) _commitController.clear();
                },
              );
            },
          ),
          const SizedBox(height: 12),
          if (widget.isSubmodule && widget.parentPointerChanged)
            BlocSelector<GitCubit, GitState, bool>(
              selector: (state) => !state.status.hasChanges,
              builder: (context, noChanges) => noChanges
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _GitBanner(
                        icon: Icons.info_outline,
                        text: l10n.git.submodulePointerChanged,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          Expanded(
            child:
                BlocSelector<
                  GitCubit,
                  GitState,
                  (
                    bool,
                    GitChangesTreeViewData,
                    GitChangesTreeViewData,
                    GitChangesTreeViewData,
                  )
                >(
                  selector: (state) => (
                    state.status.hasChanges,
                    state.stagedTreeView,
                    state.changesTreeView,
                    state.unversionedTreeView,
                  ),
                  builder: (context, data) {
                    final (
                      hasChanges,
                      stagedTreeView,
                      changesTreeView,
                      unversionedTreeView,
                    ) = data;
                    if (!hasChanges) {
                      final cs = Theme.of(context).colorScheme;
                      return Center(
                        child: Text(
                          l10n.git.noChanges,
                          style: TpTextStyles.of(
                            context,
                          ).smColored(cs.onSurfaceVariant),
                        ),
                      );
                    }
                    if (!_changesListReady) {
                      return const SizedBox.shrink();
                    }
                    return GitChangesTreeList(
                      stagedTreeView: stagedTreeView,
                      changesTreeView: changesTreeView,
                      unversionedTreeView: unversionedTreeView,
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
                  },
                ),
          ),
        ],
      ),
    );
  }
}

/// Repo-relative, `/`-separated path for [absolutePath] under [repoRoot], or an
/// empty string when the path is the root itself or outside the repo.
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

/// Resolves which repo cubit and work-plane target own [absolutePath], using
/// the deepest workspace root that contains it.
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

class _GitCenteredHint extends StatelessWidget {
  const _GitCenteredHint({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: cs.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TpTextStyles.of(context).smColored(cs.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

class _GitBanner extends StatelessWidget {
  const _GitBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TpTextStyles.of(
                context,
              ).xsColored(cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// 14 px in-button spinner for the operation that owns the click.
Widget? _spinnerFor(GitOperation? current, GitOperation target) {
  if (current != target) return null;
  return const SizedBox(
    width: 14,
    height: 14,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

class _Header extends StatefulWidget {
  const _Header({
    required this.branch,
    required this.ahead,
    required this.behind,
    required this.allFoldersExpanded,
    required this.amend,
    required this.canAmend,
    required this.onAmend,
    required this.generating,
    required this.canGenerate,
    required this.operation,
    required this.loading,
    required this.onGenerate,
    required this.onRefresh,
    required this.onFetch,
    required this.onPush,
    required this.onPull,
    required this.onToggleExpandAll,
    required this.onOpenGraph,
    this.onDiscardSelected,
    this.onDiscardAll,
  });

  final String branch;
  final int ahead;
  final int behind;

  /// Active operation, if any; drives the per-button spinner.
  final GitOperation? operation;

  /// First-load spinner for the current root.
  final bool loading;
  final bool allFoldersExpanded;
  final bool amend;
  final bool canAmend;
  final ValueChanged<bool> onAmend;
  final bool generating;
  final bool canGenerate;
  final VoidCallback onGenerate;
  final VoidCallback onRefresh;
  final VoidCallback onFetch;
  final VoidCallback onPush;
  final VoidCallback onPull;
  final VoidCallback onToggleExpandAll;
  final VoidCallback onOpenGraph;
  final VoidCallback? onDiscardSelected;
  final VoidCallback? onDiscardAll;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  static const double _branchRowCounterMinWidth = 120;

  final ScrollController _toolbarScrollController = ScrollController();

  @override
  void dispose() {
    _toolbarScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final operation = widget.operation;
    final busy = operation != null || widget.loading;
    final branchBusy =
        operation == GitOperation.checkout ||
        operation == GitOperation.branchCreate;

    return Row(
      children: [
        Flexible(
          flex: 1,
          child: Tooltip(
            message: l10n.gitGraph.title,
            child: TpHover(
              onTap: widget.onOpenGraph,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final showAheadBehind =
                        constraints.maxWidth >= _branchRowCounterMinWidth;
                    return Row(
                      children: [
                        if (branchBusy)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            Icons.account_tree_outlined,
                            size: 16,
                            color: cs.primary,
                          ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            widget.branch,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TpTextStyles.of(context).smSemibold,
                          ),
                        ),
                        if (showAheadBehind &&
                            (widget.ahead > 0 || widget.behind > 0)) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l10n.git.aheadBehind(
                                ahead: widget.ahead,
                                behind: widget.behind,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: TpTextStyles.of(
                                context,
                              ).xsColored(cs.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Align(
                alignment: Alignment.centerRight,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                  child: SingleChildScrollView(
                    controller: _toolbarScrollController,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: l10n.gitGraph.title,
                          child: TpHover(
                            onTap: widget.onOpenGraph,
                            borderRadius: BorderRadius.circular(6),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 4,
                              ),
                              child: Icon(
                                Icons.account_tree_outlined,
                                size: 16,
                              ),
                            ),
                          ),
                        ),
                        if (widget.loading)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: Checkbox(
                                key: const ValueKey('git-amend-checkbox'),
                                value: widget.amend,
                                onChanged: widget.canAmend
                                    ? (v) => widget.onAmend(v ?? false)
                                    : null,
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              l10n.git.amend,
                              style: TpTextStyles.of(context).sm,
                            ),
                          ],
                        ),
                        TpIconButton(
                          icon: widget.allFoldersExpanded
                              ? Icons.unfold_less
                              : Icons.unfold_more,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: widget.allFoldersExpanded
                              ? l10n.treeCollapseAllFolders
                              : l10n.treeExpandAllFolders,
                          onTap: widget.onToggleExpandAll,
                        ),
                        TpActionMenuButton(
                          tooltip: l10n.git.discard,
                          icon:
                              _spinnerFor(operation, GitOperation.discard) ??
                              const Icon(Icons.undo, size: 18),
                          size: TpIconButton.kCompactSize,
                          specs: [
                            TpActionMenuSpec.item(
                              value: 'selected',
                              label: l10n.git.discardSelected,
                              icon: Icons.delete_outline,
                              enabled:
                                  !busy && widget.onDiscardSelected != null,
                            ),
                            TpActionMenuSpec.item(
                              value: 'all',
                              label: l10n.git.discardAllUnstaged,
                              icon: Icons.undo,
                              destructive: true,
                              enabled: !busy,
                            ),
                          ],
                          onSelected: (value) {
                            if (value == 'selected') {
                              widget.onDiscardSelected?.call();
                            }
                            if (value == 'all') widget.onDiscardAll?.call();
                          },
                        ),
                        TpIconButton(
                          key: const ValueKey('git-generate-commit-button'),
                          icon: Icons.auto_awesome_outlined,
                          iconWidget: widget.generating
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : null,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: l10n.git.generateCommitMessage,
                          enabled: widget.canGenerate,
                          onTap: widget.onGenerate,
                        ),
                        TpAnimatedIconButton(
                          key: const ValueKey('git-fetch-button'),
                          icon: Icons.cloud_download_outlined,
                          busy: operation == GitOperation.fetch,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: operation == GitOperation.fetch
                              ? l10n.git.fetching
                              : l10n.git.fetch,
                          enabled: !busy,
                          onPressed: widget.onFetch,
                        ),
                        TpAnimatedIconButton(
                          key: const ValueKey('git-pull-button'),
                          icon: Icons.download_outlined,
                          busy: operation == GitOperation.pull,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: operation == GitOperation.pull
                              ? l10n.git.pulling
                              : l10n.git.pull,
                          enabled: !busy,
                          onPressed: widget.onPull,
                        ),
                        TpAnimatedIconButton(
                          key: const ValueKey('git-push-button'),
                          icon: Icons.upload_outlined,
                          busy: operation == GitOperation.push,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: operation == GitOperation.push
                              ? l10n.git.pushing
                              : l10n.git.push,
                          enabled: !busy,
                          onPressed: widget.onPush,
                        ),
                        TpAnimatedIconButton(
                          key: const ValueKey('git-refresh-button'),
                          icon: Icons.refresh,
                          busy: operation == GitOperation.refresh,
                          compact: true,
                          size: TpIconButton.kCompactSize,
                          tooltip: operation == GitOperation.refresh
                              ? l10n.git.refreshing
                              : l10n.git.refresh,
                          enabled: !busy,
                          onPressed: widget.onRefresh,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CommitBox extends StatelessWidget {
  const _CommitBox({
    required this.controller,
    required this.hint,
    required this.canCommit,
    required this.amend,
    required this.committing,
    required this.generating,
    required this.generatingHint,
    required this.onChanged,
    required this.onCommit,
  });

  final TextEditingController controller;
  final String hint;
  final bool canCommit;
  final bool amend;
  final bool committing;
  final bool generating;
  final String generatingHint;
  final ValueChanged<String> onChanged;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Builder(
                builder: (context) {
                  final bodyStyle = TpTextStyles.of(context).md;
                  return TpTextarea(
                    controller: controller,
                    minHeight: tpTextareaHeightForLines(bodyStyle, lines: 2),
                    maxHeight: tpTextareaHeightForLines(bodyStyle, lines: 6),
                    enabled: !generating && !committing,
                    decoration: InputDecoration(
                      hintText: generating ? generatingHint : hint,
                      isDense: true,
                    ),
                    onChanged: onChanged,
                  );
                },
              ),
            ),
          ],
        ),
        if (generating) ...[
          const SizedBox(height: 6),
          const LinearProgressIndicator(minHeight: 2),
        ],
        const SizedBox(height: 8),
        FilledButton(
          key: const ValueKey('git-commit-button'),
          onPressed: canCommit ? onCommit : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (committing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(amend ? Icons.edit_outlined : Icons.check, size: 16),
              const SizedBox(width: 8),
              Text(
                committing
                    ? l10n.git.committing
                    : amend
                    ? l10n.git.amendCommit
                    : l10n.git.commit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
