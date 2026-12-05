import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../cubits/launch_profile_cubit.dart';
import '../../../cubits/layout_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../cubits/run_cubit.dart';
import '../../../cubits/session_groups_cubit.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../cubits/workspace_tools_cubit.dart';
import '../../../models/layout_preferences.dart';
import '../../../models/workspace.dart';
import '../../../services/commands/run_command_registrar.dart';
import '../../../services/commands/workspace_content_search_command_registrar.dart';
import '../../../services/commands/workspace_search_command_registrar.dart';
import '../../../services/workspace/workspace_run_registry.dart';
import '../../../services/io/local_filesystem.dart';
import '../../../services/workspace/workspace_tools_scope.dart';
import '../../../services/workspace/workspace_tools_scope_registry.dart';
import '../../../services/search/content_search_slices.dart';
import '../../../services/workspace/workspace_worktree_registry.dart';
import '../../../services/workspace/workspace_session_groups_registry.dart';
import '../../../utils/session/workspace_tab_session_scope.dart';
import '../../../utils/ui/app_keys.dart';
import '../../../utils/workspace/workspace_active_context.dart';
import '../../../utils/workspace/workspace_new_chat_active.dart';
import '../../../widgets/right_tools/right_tool_ids.dart';
import '../../../widgets/right_tools/right_tools_panel.dart';
import '../../../widgets/right_tools/right_tools_tool_preferences.dart';
import '../../../widgets/workspace_terminal_panel.dart';
import '../../chat_page.dart';
import '../../../widgets/workbench/workbench_shell_run_sync.dart';
import '../../workspace_ide/workspace_ide_shell.dart';
import 'workspace_ide_center.dart';
import 'workspace_route_active_scope.dart';
import 'workspace_search_dialog.dart';
import 'workspace_sidebar.dart';
import 'workspace_tools_scope_sync.dart';

class WorkspaceSplitPane extends StatefulWidget {
  const WorkspaceSplitPane({
    required this.workspace,
    required this.tabScopeId,
    this.showManage = false,
    this.manageOverlay,
    super.key,
  });

  final Workspace workspace;
  final String tabScopeId;
  final bool showManage;
  final Widget? manageOverlay;

  /// Debug-only build counter keyed by workspace id, for rebuild-isolation
  /// tests. Populated inside an `assert` so release/profile pay nothing.
  @visibleForTesting
  static final Map<String, int> debugBuildCounts = <String, int>{};

  @override
  State<WorkspaceSplitPane> createState() => _WorkspaceSplitPaneState();
}

class _WorkspaceSplitPaneState extends State<WorkspaceSplitPane> {
  /// Bridges an IDE-shell split drag to center shell terminals' PTY resize hold.
  /// Owned here so it shares a lifetime with the workbench shell surfaces.
  final _terminalHold = WorkspaceTerminalHoldHandle();
  RunCubit? _boundRunCubit;
  RunCommandHost? _runCommandHost;
  WorkspaceSearchHost? _workspaceSearchHost;
  WorkspaceContentSearchHost? _contentSearchHost;
  late final void Function() _openWorkspaceSearch = _openSearch;
  late final void Function() _openContentSearch = _openContentSearchPanel;

  /// Bumped to focus the content-search query field; owned here so kept-alive
  /// workspace tabs keep the pending-focus channel across pane remounts.
  final ValueNotifier<int> _searchFocusRequest = ValueNotifier<int>(0);

  /// Activation signal for this tab. Subscribed instead of registering an
  /// inherited dependency so a background tab is not rebuilt on tab switches.
  ValueListenable<bool>? _activeListenable;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _runCommandHost = context.read<RunCommandHost>();
    _workspaceSearchHost = context.read<WorkspaceSearchHost>();
    _contentSearchHost = context.read<WorkspaceContentSearchHost>();
    _bindActiveListenable();
    _syncHostBindings();
  }

  void _bindActiveListenable() {
    final next = WorkspaceRouteActiveScope.peekActiveListenableOf(context);
    if (identical(next, _activeListenable)) return;
    _activeListenable?.removeListener(_syncHostBindings);
    _activeListenable = next;
    _activeListenable?.addListener(_syncHostBindings);
  }

  void _syncHostBindings() {
    if (!mounted) return;
    _syncRunCommandHost();
    _syncWorkspaceSearchHost();
    _syncContentSearchHost();
  }

  @override
  void dispose() {
    _activeListenable?.removeListener(_syncHostBindings);
    final cubit = _boundRunCubit;
    final host = _runCommandHost;
    if (cubit != null && host != null) {
      host.unbind(cubit);
    }
    _boundRunCubit = null;
    _workspaceSearchHost?.unbind(_openWorkspaceSearch);
    _contentSearchHost?.unbind(_openContentSearch);
    _searchFocusRequest.dispose();
    super.dispose();
  }

  void _openSearch() {
    if (!mounted) return;
    // This state sits above WorkspaceToolsScopeSync, so the scope has to be
    // read from its cubit (the same one provided below); the slice builder
    // falls back to a single local slice only when the plane has not resolved
    // yet. The pre-resolution stand-in root is the first workspace folder.
    final scopeCubit = context.read<WorkspaceToolsScopeRegistry>().cubitFor(
      tabScopeId: widget.tabScopeId,
      lifecycle: context.read<ChatCubit>().lifecycle,
    );
    final scopeState = scopeCubit.state;
    unawaited(
      showWorkspaceSearchDialog(
        context,
        workspace: widget.workspace,
        slices: contentSearchSlicesForScope(
          scope: scopeState,
          cwd: widget.workspace.firstFolderPath,
          fallbackFs: scopeState.tools?.context.filesystem ?? LocalFilesystem(),
        ),
      ),
    );
  }

  void _syncWorkspaceSearchHost() {
    final host = _workspaceSearchHost;
    if (host == null) return;
    final routeActive = WorkspaceRouteActiveScope.peekRouteActiveOf(context);
    if (routeActive) {
      host.bind(_openWorkspaceSearch);
    } else {
      host.unbind(_openWorkspaceSearch);
    }
  }

  void _syncContentSearchHost() {
    final host = _contentSearchHost;
    if (host == null) return;
    final routeActive = WorkspaceRouteActiveScope.peekRouteActiveOf(context);
    if (routeActive) {
      host.bind(_openContentSearch);
    } else {
      host.unbind(_openContentSearch);
    }
  }

  /// Ctrl+Shift+F: reveal the right-tools pane, select the content-search
  /// tab, then focus its query field.
  void _openContentSearchPanel() {
    if (!mounted) return;
    final workbench = context.read<WorkbenchCubit>();
    final layout = context.read<LayoutCubit>();
    final prefs = layout.state.preferences;
    if (!prefs.searchVisible) return;

    if (workspaceNewChatActive(workbench, widget.tabScopeId)) {
      layout.setLandingRightToolsOverride(true);
    } else {
      layout.setRightToolsVisible(true);
    }

    context.read<WorkspaceToolsCubit>().ensureOpenAndSelect(
      widget.tabScopeId,
      RightToolIds.search,
    );

    // Defer the focus bump until the search panel has (re)mounted so it is
    // not lost to the panel's ValueListenable listener registration; keep
    // bumping a few frames in case the right-tools pane had to remount
    // (hidden -> visible) before the panel attached its listener.
    void bump() => _searchFocusRequest.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      bump();
      var remaining = 3;
      void retry() {
        if (!mounted || remaining <= 0) return;
        remaining--;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          bump();
          retry();
        });
      }

      retry();
    });
  }

  void _syncRunCommandHost() {
    final host = _runCommandHost;
    if (host == null) return;
    final routeActive = WorkspaceRouteActiveScope.peekRouteActiveOf(context);
    final runCubit = context.read<WorkspaceRunRegistry>().cubitFor(
      tabScopeId: widget.tabScopeId,
      workspaceId: widget.workspace.workspaceId,
      folders: widget.workspace.folders,
    );
    if (routeActive) {
      host.bind(runCubit);
      _boundRunCubit = runCubit;
    } else if (identical(_boundRunCubit, runCubit)) {
      host.unbind(runCubit);
      _boundRunCubit = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      WorkspaceSplitPane.debugBuildCounts.update(
        widget.workspace.workspaceId,
        (v) => v + 1,
        ifAbsent: () => 1,
      );
      return true;
    }());
    final chatLifecycle = context.read<ChatCubit>().lifecycle;
    final scopeCubit = context.read<WorkspaceToolsScopeRegistry>().cubitFor(
      tabScopeId: widget.tabScopeId,
      lifecycle: chatLifecycle,
    );
    final worktreeCubit = context.read<WorkspaceWorktreeRegistry>().cubitFor(
      workspaceId: widget.workspace.workspaceId,
      repoPath: widget.workspace.firstFolderPath,
    );
    final sessionGroupsCubit = context
        .read<WorkspaceSessionGroupsRegistry>()
        .cubitFor(widget.workspace.workspaceId);
    final runCubit = context.read<WorkspaceRunRegistry>().cubitFor(
      tabScopeId: widget.tabScopeId,
      workspaceId: widget.workspace.workspaceId,
      folders: widget.workspace.folders,
    );
    return MultiBlocProvider(
      providers: [
        BlocProvider<WorkspaceToolsScopeCubit>.value(value: scopeCubit),
        BlocProvider<WorktreeCubit>.value(value: worktreeCubit),
        BlocProvider<RunCubit>.value(value: runCubit),
        BlocProvider<SessionGroupsCubit>.value(value: sessionGroupsCubit),
      ],
      child: BlocBuilder<WorktreeCubit, WorktreeState>(
        buildWhen: (a, b) => a.currentWorktreePath != b.currentWorktreePath,
        builder: (context, wt) {
          final cwd = wt.currentWorktreePath.isNotEmpty
              ? wt.currentWorktreePath
              : widget.workspace.firstFolderPath;
          // The unbound landing swap is the single-group fast path: it skips
          // ChatPageShell projection entirely. With split groups the center
          // keeps rendering the split view and the landing group hosts its own
          // compose pane (WorkbenchGroupHost).
          final composeLanding = context.select<WorkbenchCubit, bool>(
            (w) =>
                w.centerLayout(widget.tabScopeId).groups.length == 1 &&
                w.centerLandingActive(widget.tabScopeId),
          );
          final landingInitialText = context.select<WorkbenchCubit, String?>(
            (w) => w.centerLandingInitialText(widget.tabScopeId),
          );
          final landingInitialTextRevision = context
              .select<WorkbenchCubit, int>(
                (w) => w.centerLandingInitialTextRevision(widget.tabScopeId),
              );
          final landingReferenceSessionId = context
              .select<WorkbenchCubit, String?>(
                (w) => w.centerLandingReferenceSessionId(widget.tabScopeId),
              );
          final landingFocusRevision = context.select<WorkbenchCubit, int>(
            (w) => w.centerLandingFocusRevision(widget.tabScopeId),
          );
          return WorkspaceToolsScopeSync(
            workspace: widget.workspace,
            cwd: cwd,
            tabScopeId: widget.tabScopeId,
            child: WorkbenchShellRunSync(
              workspaceId: widget.workspace.workspaceId,
              tabScopeId: widget.tabScopeId,
              holdHandle: _terminalHold,
              child: WorkspaceIdeShell(
                composeLanding: composeLanding,
                terminalHold: _terminalHold,
                showManage: widget.showManage,
                manageOverlay: widget.manageOverlay,
                onOpenWorkspaceManagement: () =>
                    openWorkspaceManagementRoute(context, widget.workspace),
                left: WorkspaceSidebar(
                  workspace: widget.workspace,
                  tabScopeId: widget.tabScopeId,
                  embedFooter:
                      !(TpSidebarScope.maybeOf(context)?.isMobile ?? false),
                ),
                // Unbound Chat pane skips ChatPageShell / workbench projection.
                center: buildWorkspaceIdeCenter(
                  newChat: composeLanding,
                  workspace: widget.workspace,
                  initialText: landingInitialText,
                  initialTextRevision: landingInitialTextRevision,
                  referencedSessionId: landingReferenceSessionId,
                  landingFocusRevision: landingFocusRevision,
                  chatPage: ChatPage(
                    cwd: cwd,
                    additionalPaths: widget.workspace.extraFolderPaths,
                    workspaceId: widget.workspace.workspaceId,
                    tabScopeId: widget.tabScopeId,
                    holdHandle: _terminalHold,
                  ),
                ),
                // Side panes are off the first-open critical path: chrome +
                // landing paint first, then tools mount.
                right: TpDeferredMountShell(
                  delayFrames: 2,
                  child: _WorkspaceRightToolsPane(
                    cwd: cwd,
                    additionalPaths: widget.workspace.extraFolderPaths,
                    workspaceId: widget.workspace.workspaceId,
                    tabScopeId: widget.tabScopeId,
                    searchFocusRequest: _searchFocusRequest,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Right-tools pane for the IDE shell. Resolves its own active context so chat
/// churn only rebuilds this subtree, not the whole shell / center.
class _WorkspaceRightToolsPane extends StatelessWidget {
  const _WorkspaceRightToolsPane({
    required this.cwd,
    required this.additionalPaths,
    required this.workspaceId,
    required this.tabScopeId,
    required this.searchFocusRequest,
  });

  final String cwd;
  final List<String> additionalPaths;
  final String workspaceId;
  final String tabScopeId;
  final ValueNotifier<int> searchFocusRequest;

  @override
  Widget build(BuildContext context) {
    final chat = context.read<ChatCubit>();
    // Select only the fields this right-tools pane actually reads — avoids
    // rebuilding the tools subtree on every session working-state change.
    // Rebuild whenever the bar's center-active session changes so the
    // team/personal context is never stale after a direct session switch.
    final _ = context.select<WorkbenchCubit, String?>(
      (w) => scopedActiveSessionId(w, tabScopeId),
    );
    final active = WorkspaceActiveContext.resolve(
      workbench: context.read<WorkbenchCubit>(),
      chat: chat,
      launchProfiles: context.read<LaunchProfileCubit>(),
      tabScopeId: tabScopeId,
    );
    final tools = context.select<LayoutCubit, RightToolsToolPreferences>((c) {
      return RightToolsToolPreferences.from(c.state.preferences);
    });
    // Do NOT select rightToolsVisible here: MultiPane clips the slot. Selecting
    // visibility would rebuild [RightToolsPanel] on every show/hide.
    return RightToolsPanel(
      cwd: cwd,
      additionalPaths: additionalPaths,
      preferences: LayoutPreferences(
        fileTreeVisible: tools.fileTreeVisible,
        gitVisible: tools.gitVisible,
        searchVisible: tools.searchVisible,
        membersVisible: tools.membersVisible,
        boardVisible: tools.boardVisible,
      ),
      panelKey: AppKeys.rightToolsPanel,
      dismissDrawerOnAction: false,
      isPersonalContext: active.isPersonal,
      team: active.team,
      workspaceId: workspaceId,
      toolsScopeId: tabScopeId,
      searchFocusRequest: searchFocusRequest,
    );
  }
}
