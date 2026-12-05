import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../../cubits/chat_cubit.dart';
import '../../../cubits/layout_cubit.dart';
import '../../../cubits/member_presence_cubit.dart';
import '../../../cubits/session_groups_cubit.dart';
import '../../../cubits/shortcut_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../cubits/workbench/workbench_split_layout.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/app_session.dart';
import '../../../models/session_group.dart';
import '../../../models/workspace.dart';
import '../../../pages/home_workspace/home_workspace_route.dart';
import '../../../services/commands/command_ids.dart';
import '../../../services/commands/command_tooltip.dart';
import '../../../services/commands/key_chord.dart';
import '../../../services/git/git_worktree_service.dart';
import '../../../services/io/local_filesystem.dart';
import '../../../widgets/home_storage_scope.dart';
import '../../../services/search/content_search_slices.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../services/workspace/workspace_tools_scope.dart';
import '../../../utils/session/session_project_grouping.dart';
import '../../../utils/workspace/workspace_chrome_profile.dart';
import 'session_group_section.dart';
import 'worktree_create_dialog.dart';
import 'worktree_group_section.dart';
import '../../../utils/ui/app_keys.dart';
import '../../../utils/session/app_session_sort.dart';
import '../../../utils/debounce/debounce.dart';
import '../../../utils/session/running_session_ids.dart';
import '../../../widgets/remote_activity_builder.dart';
import '../../../utils/session/session_archive_filter.dart';
import '../../../utils/session/session_list_structure.dart';
import '../../../utils/session/session_lookup.dart';
import '../../../utils/session/session_reorder_merge.dart';
import '../../../utils/session/workspace_sessions.dart';
import '../../../utils/session/workspace_tab_session_scope.dart';
import 'project_tree_section.dart';
import 'running_sessions_scroll.dart';
import 'workspace_sidebar_probe.dart';
import 'workspace_sidebar_row_metrics.dart';
import '../../../widgets/sidebar_session_tile.dart';
import 'workspace_automations_section.dart';
import 'workspace_search_dialog.dart';
import 'workspace_session_actions.dart';

/// Navigates to workspace manage view for [workspace].
void openWorkspaceManagementRoute(BuildContext context, Workspace workspace) {
  // Closing the drawer is a narrow-only concern: there the manage entry lives
  // inside the mobile drawer, so it must slide shut before manage takes over.
  // On desktop `sidebarVisible` / `rightToolsVisible` are the persistent
  // docked-pane intent — clearing them here would leave the sidebar hidden
  // after leaving manage (user has to re-toggle it), so skip it when wide.
  final isMobile = TpSidebarScope.maybeOf(context)?.isMobile ?? false;
  if (isMobile) {
    try {
      context.read<LayoutCubit>().closeMobileWorkspaceDrawer();
    } on ProviderNotFoundException {
      // Isolated tests may not mount [LayoutCubit].
    }
  }
  final location = GoRouterState.of(context).uri.toString();
  final routeProfile = HomeWorkspaceRoute.profile(location);
  final profileId = workspaceChromeProfileId(
    workspace,
    routeProfileId: routeProfile,
  );
  context.go(
    Uri(
      path: '/home-v2/workspace/${workspace.workspaceId}',
      queryParameters: {'profile': profileId, 'view': 'manage'},
    ).toString(),
  );
}

/// Shared resize limits for [WorkspaceSidebar].
class WorkspaceSidebarLayout {
  const WorkspaceSidebarLayout._();

  static const double defaultWidth = 280;
  static const double minWidth = 220;
  static const double maxWidth = 480;
}

enum _WorkspaceSidebarView { groups, projectTree }

const _conversationSectionGap = 14.0;
const _conversationHeaderBottomPadding = 8.0;
const _normalConversationHeaderHeight =
    tpSegmentedControlMinHeight + _conversationHeaderBottomPadding;
const _archiveConversationHeaderHeight =
    TpIconButton.kCompactSize + _conversationHeaderBottomPadding;

/// Absolute ceiling for the "Open" sessions strip, and the share of the
/// sidebar it may ever occupy. Without a cap a long open-tab list (startup
/// restore especially) starves the conversation history below it — that
/// history lives in the `Expanded` after this section and collapses to zero.
const _runningSessionsMaxHeight = 360.0;
const _runningSessionsViewportFraction = 0.45;

/// Workspace conversation sidebar.
class WorkspaceSidebar extends StatefulWidget {
  const WorkspaceSidebar({
    required this.workspace,
    required this.tabScopeId,
    this.embedFooter = true,
    super.key,
  });

  final Workspace workspace;
  final String tabScopeId;
  final bool embedFooter;

  @override
  State<WorkspaceSidebar> createState() => _WorkspaceSidebarState();
}

class _WorkspaceSidebarState extends State<WorkspaceSidebar> {
  AppSessionSort _sessionSort = AppSessionSort.recentlyUpdated;
  bool _showingArchive = false;
  _WorkspaceSidebarView _view = _WorkspaceSidebarView.groups;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final toolsContext = WorkspaceToolsScope.maybeOf(context)?.tools?.context;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_showingArchive) ...[
            _SidebarActionTile(
              key: AppKeys.newChatSidebarTile,
              icon: Icons.edit_outlined,
              label: l10n.homeWorkspace.newConversation,
              enabled: true,
              onTap: throttledAsync(
                'workspace_sidebar_new_chat',
                () => _startNewConversation(context),
              ),
            ),
            const SizedBox(height: 4),
            WorkspaceAutomationsSection(workspace: widget.workspace),
            const SizedBox(height: 4),
            Builder(
              builder: (context) {
                context.select<ShortcutCubit, Map<String, List<KeyChord>>>(
                  (c) => c.state.overrides,
                );
                return _SidebarActionTile(
                  key: AppKeys.searchSidebarTile,
                  icon: Icons.search_outlined,
                  label: l10n.workspace.searchTitle,
                  tooltip: commandTooltip(
                    context,
                    l10n.workspace.searchTitle,
                    CommandIds.workspaceSearch,
                  ),
                  enabled: true,
                  onTap: throttledTap(
                    'workspace_sidebar_search',
                    () => _openWorkspaceSearch(context),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
          ],
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final headerHeight = _showingArchive
                    ? _archiveConversationHeaderHeight
                    : _normalConversationHeaderHeight;
                final maxRunningHeight = math.min(
                  (constraints.maxHeight -
                          _conversationSectionGap -
                          headerHeight)
                      .clamp(0.0, double.infinity)
                      .toDouble(),
                  math.min(
                    _runningSessionsMaxHeight,
                    constraints.maxHeight * _runningSessionsViewportFraction,
                  ),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      key: const ValueKey(
                        'workspace-sidebar-running-sessions-slot',
                      ),
                      constraints: BoxConstraints(maxHeight: maxRunningHeight),
                      child: _RunningSessionsHost(
                        workspace: widget.workspace,
                        tabScopeId: widget.tabScopeId,
                      ),
                    ),
                    const SizedBox(height: _conversationSectionGap),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
                      child: _showingArchive
                          ? Row(
                              children: [
                                TpIconButton(
                                  icon: Icons.arrow_back_rounded,
                                  compact: true,
                                  size: TpIconButton.kCompactSize,
                                  tooltip: l10n.back,
                                  onTap: () =>
                                      setState(() => _showingArchive = false),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    l10n.session.archiveTitle,
                                    style: TpTextStyles.of(context).mutedSm,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Theme(
                                          data: Theme.of(context).copyWith(
                                            textTheme: Theme.of(context)
                                                .textTheme
                                                .copyWith(
                                                  labelLarge: TpTextStyles.of(
                                                    context,
                                                  ).sm,
                                                ),
                                          ),
                                          child: TpSegmentedControl(
                                            key: const ValueKey(
                                              'workspace-sidebar-view-switcher',
                                            ),
                                            totalSwitches: 2,
                                            initialLabelIndex:
                                                _view ==
                                                    _WorkspaceSidebarView.groups
                                                ? 0
                                                : 1,
                                            labels: [
                                              l10n.workspace.sidebarGroupsView,
                                              l10n
                                                  .workspace
                                                  .sidebarProjectTreeView,
                                            ],
                                            icons: const [
                                              Icons.tag_outlined,
                                              Icons.folder_outlined,
                                            ],
                                            customWidths: const [88, 104],
                                            tooltips: [
                                              l10n.workspace.sidebarGroupsView,
                                              l10n
                                                  .workspace
                                                  .sidebarProjectTreeView,
                                            ],
                                            onToggle: (index) {
                                              if (index == null) return;
                                              setState(() {
                                                _view = index == 0
                                                    ? _WorkspaceSidebarView
                                                          .groups
                                                    : _WorkspaceSidebarView
                                                          .projectTree;
                                              });
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    _SessionSortButton(
                                      sort: _sessionSort,
                                      onChanged: (s) =>
                                          setState(() => _sessionSort = s),
                                    ),
                                    if (_view ==
                                        _WorkspaceSidebarView.groups) ...[
                                      const SizedBox(width: 2),
                                      TpIconButton(
                                        icon: Icons.new_label_outlined,
                                        compact: true,
                                        size: TpIconButton.kCompactSize,
                                        tooltip:
                                            l10n.session.groupCreateTooltip,
                                        onTap: throttledTap(
                                          'workspace_sidebar_new_group',
                                          () => unawaited(
                                            _createSessionGroup(context),
                                          ),
                                        ),
                                      ),
                                    ] else if (toolsContext != null &&
                                        worktreeManagementEnabled(
                                          toolsContext,
                                        )) ...[
                                      const SizedBox(width: 2),
                                      TpAnimatedIconButton(
                                        icon: Icons.refresh_rounded,
                                        compact: true,
                                        size: TpIconButton.kCompactSize,
                                        tooltip: l10n.worktree.refreshTooltip,
                                        onPressed: () {
                                          final cubit = context
                                              .read<WorktreeCubit>();
                                          final repoPath =
                                              cubit.state.repoPath
                                                  .trim()
                                                  .isNotEmpty
                                              ? cubit.state.repoPath
                                              : widget
                                                    .workspace
                                                    .firstFolderPath;
                                          return cubit.load(
                                            repoPath,
                                            force: true,
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 2),
                                      TpIconButton(
                                        icon: Icons.account_tree_outlined,
                                        compact: true,
                                        size: TpIconButton.kCompactSize,
                                        tooltip:
                                            l10n.worktree.newWorktreeTooltip,
                                        onTap: throttledTap(
                                          'workspace_sidebar_new_worktree',
                                          () => unawaited(
                                            _createWorktree(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(width: 2),
                                    TpIconButton(
                                      icon: Icons.archive_outlined,
                                      compact: true,
                                      size: TpIconButton.kCompactSize,
                                      tooltip: l10n.session.archiveEntryTooltip,
                                      onTap: () => setState(
                                        () => _showingArchive = true,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                    ),
                    Expanded(
                      child: _showingArchive
                          ? _ArchivedConversationList(
                              workspace: widget.workspace,
                              tabScopeId: widget.tabScopeId,
                              sessionSort: _sessionSort,
                            )
                          : _ConversationListHost(
                              workspace: widget.workspace,
                              tabScopeId: widget.tabScopeId,
                              sessionSort: _sessionSort,
                              view: _view,
                              onSessionsReordered: _onSessionsReordered,
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (widget.embedFooter) ...[
            const SizedBox(height: 8),
            Divider(
              height: 1,
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 4),
            _SidebarActionTile(
              key: AppKeys.homeWorkspaceWorkspaceManagementTile,
              icon: Icons.tune_outlined,
              label: l10n.homeWorkspace.workspaceManagement,
              onTap: throttledTap(
                'workspace_sidebar_manage',
                () => _openWorkspaceManagement(context),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _openWorkspaceManagement(BuildContext context) {
    openWorkspaceManagementRoute(context, widget.workspace);
  }

  void _openWorkspaceSearch(BuildContext context) {
    // Same source as the file-tree / git panels; a single local slice only
    // before the tools plane has resolved.
    final scopeState = WorkspaceToolsScope.maybeOf(context);
    unawaited(
      showWorkspaceSearchDialog(
        context,
        workspace: widget.workspace,
        slices: contentSearchSlicesForScope(
          scope: scopeState ?? const WorkspaceToolsScopeState(),
          cwd: widget.workspace.firstFolderPath,
          fallbackFs:
              scopeState?.tools?.context.filesystem ?? LocalFilesystem(),
        ),
      ),
    );
  }

  /// Drag always available; dropping stamps [AppSession.sortOrder] and switches
  /// the sidebar to manual order so a time-based re-sort cannot undo the drop.
  void _onSessionsReordered(List<String> orderedSessionIds) {
    if (_sessionSort != AppSessionSort.manual) {
      setState(() => _sessionSort = AppSessionSort.manual);
    }
    unawaited(context.read<ChatCubit>().reorderSessions(orderedSessionIds));
  }

  Future<void> _createSessionGroup(BuildContext context) async {
    final l10n = context.l10n;
    final name = await showTpTextPromptDialog(
      context,
      title: l10n.session.groupCreateTitle,
      labelText: l10n.session.groupNameLabel,
      confirmLabel: l10n.save,
      cancelLabel: l10n.cancel,
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    context.read<SessionGroupsCubit>().createGroup(name.trim());
  }

  Future<void> _startNewConversation(BuildContext context) async {
    await showWorkspaceComposeLanding(
      context,
      widget.workspace,
      tabScopeId: widget.tabScopeId,
    );
  }

  Future<void> _createWorktree(BuildContext context) async {
    final cubit = context.read<WorktreeCubit>();
    final tools = WorkspaceToolsScope.of(context).tools;
    if (tools == null) return;
    final repoPath = cubit.state.repoPath.trim().isNotEmpty
        ? cubit.state.repoPath
        : widget.workspace.firstFolderPath;
    final layout = WorkspaceLayout(
      teampilotRoot: homeStorageOf(context).paths.basePath,
      fs: homeStorageOf(context).fs,
    );
    await showWorktreeCreateDialog(
      context,
      repoName: _basename(repoPath),
      repoPath: repoPath,
      layout: layout.worktreePathFor,
      branchLoader: branchListLoaderFor(tools.context),
      existingWorktreePaths: [for (final wt in cubit.state.worktrees) wt.path],
      onSubmit: (result) async {
        await GitWorktreeService.forContext(tools.context).add(
          repoPath,
          result.worktreePath,
          branch: result.branch,
          baseRef: result.baseRef,
          existingBranch: result.existingBranch,
        );
        await cubit.load(repoPath, force: true);
        cubit.setCurrentWorktree(result.worktreePath);
      },
    );
  }

  static String _basename(String path) {
    final parts = path.replaceAll(r'\', '/').split('/')
      ..removeWhere((e) => e.isEmpty);
    return parts.isEmpty ? path : parts.last;
  }
}

AppSession? _sessionById(ChatState state, String sessionId) =>
    SessionLookup.byId(state.sessions, sessionId);

List<AppSession> _sessionsForStructure(
  List<AppSession> sessions,
  SessionListStructure structure,
) {
  final byId = {for (final session in sessions) session.sessionId: session};
  return [
    for (final row in structure.rows)
      if (byId[row.sessionId] case final session?) session,
  ];
}

class _RunningSessionsHost extends StatelessWidget {
  const _RunningSessionsHost({
    required this.workspace,
    required this.tabScopeId,
  });

  final Workspace workspace;
  final String tabScopeId;

  @override
  Widget build(BuildContext context) {
    // Per-split-group session ids (leaf order); empty for a single-group
    // layout, in which case the flat merged path below applies.
    final splitGroups = context.select<WorkbenchCubit, SplitSessionGroups>(
      (c) => SplitSessionGroups.fromWorkbench(c, tabScopeId),
    );
    final remote = maybeRemoteActivity(context);
    final remoteOpenIds = <String>[];
    final remoteBusyIds = <String>{};
    if (remote != null) {
      for (final entry in remote.sessions.entries) {
        if (entry.value.workspaceId != workspace.workspaceId) continue;
        remoteOpenIds.add(entry.key);
        if (entry.value.isBusy) remoteBusyIds.add(entry.key);
      }
    }
    if (splitGroups.groups.isNotEmpty) {
      final occupied = context.select<MemberPresenceCubit, Set<String>>(
        (c) => c.state.occupiedSessionIds,
      );
      final running = context.select<ChatCubit, RunningSessionIds>(
        (c) => RunningSessionIds.fromOpenSessionTabs(
          sessions: sessionsForWorkspace(workspace, c.state.sessions),
          openTabSessionIdsInOrder: [
            for (final g in splitGroups.groups) ...g.sessionIds,
          ],
          occupiedSessionIds: {...occupied, ...remoteBusyIds},
        ),
      );
      if (running.isEmpty && remoteOpenIds.isEmpty) {
        return SidebarRebuildProbe(
          key: const Key('workspace-sidebar-running-host-probe'),
          child: const SizedBox.shrink(),
        );
      }
      return SidebarRebuildProbe(
        key: const Key('workspace-sidebar-running-host-probe'),
        child: _RunningSplitGroupsSection(
          groups: splitGroups.groups,
          knownIds: running.ids.toSet(),
          extraSessionIds: remoteOpenIds,
          workspace: workspace,
          tabScopeId: tabScopeId,
        ),
      );
    }
    final openTabIds = context.select<WorkbenchCubit, OpenSessionTabIds>((c) {
      // Merged across every center split group — the sidebar's open strip
      // is a whole-surface view, not a focused-group one. Preview tabs
      // surface too (the strip mirrors what is visually open).
      final strip = c.mergedCenterStrip(tabScopeId);
      return OpenSessionTabIds.fromCenterBarOrder(
        strip.order,
        previewIds: strip.previewIds,
        includePreviews: true,
      );
    });
    final centerLayout = context.select<WorkbenchCubit, WorkbenchGroupLayout>(
      (c) => c.centerLayout(tabScopeId),
    );
    final occupied = context.select<MemberPresenceCubit, Set<String>>(
      (c) => c.state.occupiedSessionIds,
    );
    final running = context.select<ChatCubit, RunningSessionIds>(
      (c) => RunningSessionIds.fromOpenSessionTabs(
        sessions: sessionsForWorkspace(workspace, c.state.sessions),
        openTabSessionIdsInOrder: [...openTabIds.ids, ...remoteOpenIds],
        occupiedSessionIds: {...occupied, ...remoteBusyIds},
      ),
    );
    if (running.isEmpty) {
      return SidebarRebuildProbe(
        key: const Key('workspace-sidebar-running-host-probe'),
        child: const SizedBox.shrink(),
      );
    }
    return SidebarRebuildProbe(
      key: const Key('workspace-sidebar-running-host-probe'),
      child: _RunningSessionsSection(
        // Newest-opened first: the strip reads top-down while the center tab
        // bar appends rightward, so reverse the bar order for display.
        sessionIds: running.ids.reversed.toList(),
        workspace: workspace,
        tabScopeId: tabScopeId,
        groupId: centerLayout.focusedGroupId,
        groupLocked: centerLayout.lockedGroupIds.contains(
          centerLayout.focusedGroupId,
        ),
      ),
    );
  }
}

/// Equatable per-split-group view for [context.select] rebuild boundaries.
@immutable
class SplitSessionGroup {
  const SplitSessionGroup(
    this.groupId,
    this.sessionIds,
    this.focused,
    this.activeSessionId,
    this.locked,
  );

  final String groupId;
  final List<String> sessionIds;
  final bool focused;

  /// The session this group's pane is currently showing (strip activeId);
  /// highlighted faintly when the group is not the focused one.
  final String? activeSessionId;
  final bool locked;

  @override
  bool operator ==(Object other) =>
      other is SplitSessionGroup &&
      other.groupId == groupId &&
      listEquals(other.sessionIds, sessionIds) &&
      other.focused == focused &&
      other.activeSessionId == activeSessionId &&
      other.locked == locked;

  @override
  int get hashCode => Object.hash(
    groupId,
    Object.hashAll(sessionIds),
    focused,
    activeSessionId,
    locked,
  );
}

@immutable
class SplitSessionGroups {
  const SplitSessionGroups._(this.groups);

  final List<SplitSessionGroup> groups;

  static const empty = SplitSessionGroups._([]);

  static SplitSessionGroups fromWorkbench(
    WorkbenchCubit workbench,
    String workspaceId,
  ) {
    final raw = workbench.centerSessionGroups(workspaceId);
    if (raw.isEmpty) return empty;
    final layout = workbench.centerLayout(workspaceId);
    final focusedId = workbench.centerFocusedGroupId(workspaceId);
    return SplitSessionGroups._([
      for (final (groupId, ids) in raw)
        SplitSessionGroup(
          groupId,
          ids,
          groupId == focusedId,
          layout.groups[groupId]?.activeId?.sessionId,
          layout.lockedGroupIds.contains(groupId),
        ),
    ]);
  }
}

/// Change key for the sidebar's derived session list.
///
/// Compares the source list / workspace by identity: [ChatState] replaces those
/// instances whenever their content changes, so this is both cheap and exact
/// enough to skip re-sorting thousands of sessions on unrelated emits.
@immutable
class _ConversationListInputs {
  const _ConversationListInputs({
    required this.sessions,
    required this.workspace,
    required this.sort,
  });

  final List<AppSession> sessions;
  final Workspace workspace;
  final AppSessionSort sort;

  @override
  bool operator ==(Object other) {
    return other is _ConversationListInputs &&
        identical(other.sessions, sessions) &&
        identical(other.workspace, workspace) &&
        other.sort == sort;
  }

  @override
  int get hashCode => Object.hash(
    identityHashCode(sessions),
    identityHashCode(workspace),
    sort,
  );
}

class _ConversationListHost extends StatefulWidget {
  const _ConversationListHost({
    required this.workspace,
    required this.tabScopeId,
    required this.sessionSort,
    required this.view,
    required this.onSessionsReordered,
  });

  final Workspace workspace;
  final String tabScopeId;
  final AppSessionSort sessionSort;
  final _WorkspaceSidebarView view;
  final ValueChanged<List<String>> onSessionsReordered;

  @override
  State<_ConversationListHost> createState() => _ConversationListHostState();
}

class _ConversationListHostState extends State<_ConversationListHost> {
  _ConversationListInputs? _inputs;
  SessionListStructure? _structure;
  List<AppSession>? _sortedSessions;

  @override
  Widget build(BuildContext context) {
    // Register only a cheap identity key: every ChatCubit emit used to re-sort
    // the whole workspace list (1300+ sessions) even when the emit was about
    // something else (e.g. a scope flip on workspace tab activation).
    final inputs = context.select<ChatCubit, _ConversationListInputs>(
      (c) => _ConversationListInputs(
        sessions: c.state.sessions,
        workspace: widget.workspace,
        sort: widget.sessionSort,
      ),
    );
    if (_structure == null || inputs != _inputs) {
      final sessions = activeSessions(
        sessionsForWorkspace(widget.workspace, inputs.sessions),
      );
      final structure = SessionListStructure.fromSessions(
        sessions,
        sort: widget.sessionSort,
      );
      _structure = structure;
      _sortedSessions = _sessionsForStructure(sessions, structure);
      _inputs = inputs;
    }
    final structure = _structure!;
    final sortedSessions = _sortedSessions!;
    final sessionsHydrated = context.select<ChatCubit, bool>(
      (c) => c.sessionsLoadedForWorkspace(widget.workspace.workspaceId),
    );

    final listArea = TpDeferredMountShell(
      delayFrames: 1,
      placeholder: const _SessionListSkeleton(),
      child: _buildBody(
        context,
        sortedSessions,
        structure,
        sessionsHydrated: sessionsHydrated,
      ),
    );
    return SidebarRebuildProbe(
      key: const Key('workspace-sidebar-conversation-list-probe'),
      child: widget.view == _WorkspaceSidebarView.groups
          ? _buildWithManualGroups(context, listArea)
          : listArea,
    );
  }

  Widget _buildWithManualGroups(BuildContext context, Widget listArea) {
    final hasManualGroups = context.select<SessionGroupsCubit, bool>(
      (c) => c.state.ready && c.state.groups.isNotEmpty,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasManualGroups)
          Flexible(
            key: const ValueKey('workspace-sidebar-manual-groups-slot'),
            fit: FlexFit.loose,
            child: _ManualGroupsHost(
              workspace: widget.workspace,
              tabScopeId: widget.tabScopeId,
              sessionSort: widget.sessionSort,
              highlightSessionId: scopedActiveSessionId(
                context.read<WorkbenchCubit>(),
                widget.tabScopeId,
              ),
            ),
          ),
        Expanded(child: listArea),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    List<AppSession> sortedSessions,
    SessionListStructure structure, {
    required bool sessionsHydrated,
  }) {
    if (!sessionsHydrated && structure.rows.isEmpty) {
      return const _SessionListSkeleton();
    }

    if (widget.view == _WorkspaceSidebarView.projectTree) {
      final worktreeCubit = context.watch<WorktreeCubit>();
      final worktreesByProjectPath = {
        for (final folder in widget.workspace.folders)
          folder.path: worktreeCubit.worktreesForProject(folder.path),
      };
      final projectGroups = groupSessionsByProject(
        folders: widget.workspace.folders,
        sessions: sortedSessions,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
        worktreesByProjectPath: worktreesByProjectPath,
      );
      return ProjectTreeSection(
        groups: projectGroups,
        worktreesByProjectPath: worktreesByProjectPath,
        usesPosixPaths: homeStorageOf(context).usesPosixPaths,
        workspace: widget.workspace,
        tabScopeId: widget.tabScopeId,
        highlightSessionId: scopedActiveSessionId(
          context.read<WorkbenchCubit>(),
          widget.tabScopeId,
        ),
      );
    }

    if (structure.rows.isEmpty) {
      return _EmptyConversations(
        label: context.l10n.homeWorkspace.noConversations,
      );
    }
    return _buildSessionList(context, structure.sessionIds);
  }

  Widget _buildSessionList(BuildContext context, List<String> sessionIds) {
    return ReorderableListView.builder(
      padding: EdgeInsets.zero,
      itemExtent: kWorkspaceSidebarRowPaintHeight + kWorkspaceSidebarRowGap,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      buildDefaultDragHandles: false,
      itemCount: sessionIds.length,
      onReorderItem: (oldIndex, newIndex) {
        final ordered = reorderVisibleSessionIds(
          allIds: sessionIds,
          visibleIds: sessionIds,
          oldIndex: oldIndex,
          newIndex: newIndex,
        );
        widget.onSessionsReordered(ordered);
      },
      itemBuilder: (context, index) =>
          _sessionTile(context, sessionIds[index], index: index),
    );
  }

  Widget _sessionTile(
    BuildContext context,
    String sessionId, {
    int index = -1,
  }) {
    final session = _sessionById(context.read<ChatCubit>().state, sessionId);
    if (session == null) return const SizedBox.shrink();
    return SidebarSessionTile(
      key: ValueKey('workspace-sidebar-session-$sessionId'),
      session: session,
      index: index,
      highlightSessionId: scopedActiveSessionId(
        context.read<WorkbenchCubit>(),
        widget.tabScopeId,
      ),
      tapThrottleKeyPrefix: 'workspace_sidebar_session',
      onTap: () => openWorkspaceSessionTab(
        context,
        widget.workspace,
        session,
        tabScopeId: widget.tabScopeId,
      ),
    );
  }
}

class _ArchivedConversationList extends StatelessWidget {
  const _ArchivedConversationList({
    required this.workspace,
    required this.tabScopeId,
    required this.sessionSort,
  });

  final Workspace workspace;
  final String tabScopeId;
  final AppSessionSort sessionSort;

  @override
  Widget build(BuildContext context) {
    final sessions = context.select<ChatCubit, List<AppSession>>(
      (c) => sortAppSessions(
        archivedSessions(sessionsForWorkspace(workspace, c.state.sessions)),
        sort: sessionSort,
      ),
    );
    if (sessions.isEmpty) {
      return _EmptyConversations(label: context.l10n.session.archiveEmpty);
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: sessions.length,
      itemBuilder: (context, index) {
        final session = sessions[index];
        return SidebarSessionTile(
          key: ValueKey('workspace-archived-session-${session.sessionId}'),
          session: session,
          archiveMode: true,
          highlightSessionId: scopedActiveSessionId(
            context.read<WorkbenchCubit>(),
            tabScopeId,
          ),
          tapThrottleKeyPrefix: 'workspace_archived_session',
          onTap: () => openWorkspaceSessionTab(
            context,
            workspace,
            session,
            tabScopeId: tabScopeId,
          ),
        );
      },
    );
  }
}

class _RunningSessionsSection extends StatelessWidget {
  const _RunningSessionsSection({
    required this.sessionIds,
    required this.workspace,
    required this.tabScopeId,
    required this.groupId,
    required this.groupLocked,
  });

  final List<String> sessionIds;
  final Workspace workspace;
  final String tabScopeId;
  final String groupId;
  final bool groupLocked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chatState = context.read<ChatCubit>().state;
    final rows = <Widget>[
      for (final sessionId in sessionIds)
        if (_sessionById(chatState, sessionId) case final session?)
          SidebarSessionTile(
            key: ValueKey('workspace-running-session-$sessionId'),
            session: session,
            highlightSessionId: scopedActiveSessionId(
              context.read<WorkbenchCubit>(),
              tabScopeId,
            ),
            tapThrottleKeyPrefix: 'workspace_running_session',
            onTap: () => openWorkspaceSessionTab(
              context,
              workspace,
              session,
              tabScopeId: tabScopeId,
            ),
            workbenchGroupLocked: groupLocked,
            onToggleWorkbenchGroupLock: () => context
                .read<WorkbenchCubit>()
                .toggleGroupLock(tabScopeId, groupId),
          ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
          child: Text(
            l10n.workspace.runningSessionsSection,
            style: TpTextStyles.of(context).mutedSm,
          ),
        ),
        // Only the rows scroll once the strip hits its max height — the
        // section title stays pinned above the scroll view.
        Flexible(
          child: RunningSessionsScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ],
    );
  }
}

/// The open-sessions section when the center workbench is split: one
/// sub-section per split group, separated by a divider whose color marks the
/// focused column (primary), clickable to focus that group — no text header.
class _RunningSplitGroupsSection extends StatelessWidget {
  const _RunningSplitGroupsSection({
    required this.groups,
    required this.knownIds,
    required this.extraSessionIds,
    required this.workspace,
    required this.tabScopeId,
  });

  final List<SplitSessionGroup> groups;

  /// Session ids whose sessions exist in the workspace (chat cubit filter) —
  /// tiles outside this set are skipped.
  final Set<String> knownIds;

  /// Desktop-owned sessions reported by the session plane. They are not part
  /// of a local split group, so they render after the group rows.
  final List<String> extraSessionIds;
  final Workspace workspace;
  final String tabScopeId;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chatState = context.read<ChatCubit>().state;
    final workbench = context.read<WorkbenchCubit>();
    final groupedIds = {for (final group in groups) ...group.sessionIds};
    final extras = [
      for (final id in extraSessionIds)
        if (!groupedIds.contains(id)) id,
    ];
    final body = <Widget>[
      for (final (index, group) in groups.indexed)
        Column(
          key: ValueKey('workspace-running-split-${group.groupId}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (index > 0) const SizedBox(height: 6),
            ..._splitGroupSessionRows(
              context: context,
              group: group,
              knownIds: knownIds,
              chatState: chatState,
              workspace: workspace,
              tabScopeId: tabScopeId,
              workbench: workbench,
            ),
          ],
        ),
      if (extras.isNotEmpty) ...[
        if (groups.isNotEmpty) const SizedBox(height: 6),
        for (final sessionId in extras.reversed)
          if (_sessionById(chatState, sessionId) case final session?)
            SidebarSessionTile(
              key: ValueKey('workspace-running-session-$sessionId'),
              session: session,
              highlightSessionId: scopedActiveSessionId(workbench, tabScopeId),
              tapThrottleKeyPrefix: 'workspace_running_session',
              onTap: () => openWorkspaceSessionTab(
                context,
                workspace,
                session,
                tabScopeId: tabScopeId,
              ),
            ),
      ],
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
          child: Text(
            l10n.workspace.runningSessionsSection,
            style: TpTextStyles.of(context).mutedSm,
          ),
        ),
        // Only the rows scroll once the strip hits its max height — the
        // section title stays pinned above the scroll view.
        Flexible(
          child: RunningSessionsScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: body,
            ),
          ),
        ),
      ],
    );
  }
}

/// Leading vertical color bar marking a session tile's split-group
/// membership (VSCode-style active indicator). Width + color encode the
/// role, the ONLY cue for per-column state (tile fills stay reserved for
/// the focused column's selection):
///
/// - focused group's active session: 5px, primary
/// - unfocused group's active session: 4px, primary @ 55% alpha
/// - any non-active session: 3px, faint outline
///
/// Tapping the bar focuses that group.
class _SplitGroupIndicator extends StatelessWidget {
  const _SplitGroupIndicator({
    required this.groupId,
    required this.focused,
    required this.isGroupActive,
    required this.extendsIntoRowGap,
    required this.onTap,
  });

  final String groupId;
  final bool focused;

  /// The tile's session is this group's active tab (the pane's content).
  final bool isGroupActive;

  /// When true, the bar covers this tile's inter-row gap so adjacent bars abut.
  final bool extendsIntoRowGap;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (width, color) = focused && isGroupActive
        ? (5.0, cs.primary)
        : isGroupActive
        ? (4.0, cs.primary.withValues(alpha: 0.55))
        : (3.0, cs.outlineVariant.withValues(alpha: 0.6));
    return GestureDetector(
      key: ValueKey('workspace-running-group-indicator-$groupId'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      // Fixed height = tile paint surface (+ gap when not last) — avoids
      // IntrinsicHeight on long session lists while keeping a continuous rail.
      child: SizedBox(
        width: width,
        height:
            kWorkspaceSidebarRowPaintHeight +
            (extendsIntoRowGap ? kWorkspaceSidebarRowGap : 0),
        child: ColoredBox(color: color),
      ),
    );
  }
}

/// Visible session rows for one split group (filters unknown / missing ids).
List<Widget> _splitGroupSessionRows({
  required BuildContext context,
  required SplitSessionGroup group,
  required Set<String> knownIds,
  required ChatState chatState,
  required Workspace workspace,
  required String tabScopeId,
  required WorkbenchCubit workbench,
}) {
  // Newest-opened first, matching the flat strip's reversed display order.
  final visible = <AppSession>[
    for (final sessionId in group.sessionIds.reversed)
      if (knownIds.contains(sessionId))
        if (_sessionById(chatState, sessionId) case final session?) session,
  ];
  return [
    for (final (i, session) in visible.indexed)
      // Plain Row (no IntrinsicHeight): the indicator pins its own height to
      // the row metrics instead of stretching. Non-last bars extend through
      // the tile gap so the column rail reads continuous.
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SplitGroupIndicator(
            groupId: group.groupId,
            focused: group.focused,
            isGroupActive: group.activeSessionId == session.sessionId,
            extendsIntoRowGap: i < visible.length - 1,
            onTap: () => workbench.focusGroup(tabScopeId, group.groupId),
          ),
          Expanded(
            child: SidebarSessionTile(
              key: ValueKey('workspace-running-session-${session.sessionId}'),
              session: session,
              highlightSessionId: scopedActiveSessionId(workbench, tabScopeId),
              tapThrottleKeyPrefix: 'workspace_running_session',
              onTap: () => openWorkspaceSessionTab(
                context,
                workspace,
                session,
                tabScopeId: tabScopeId,
              ),
              workbenchGroupLocked: group.locked,
              onToggleWorkbenchGroupLock: () =>
                  workbench.toggleGroupLock(tabScopeId, group.groupId),
            ),
          ),
        ],
      ),
  ];
}

class _SidebarActionTile extends StatefulWidget {
  const _SidebarActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.tooltip,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;
  final String? tooltip;

  @override
  State<_SidebarActionTile> createState() => _SidebarActionTileState();
}

class _SidebarActionTileState extends State<_SidebarActionTile> {
  bool get _enabled => widget.enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final foreground = _enabled
        ? cs.onSurface
        : cs.onSurface.withValues(alpha: 0.38);

    final tile = TpHover(
      enabled: _enabled,
      onTap: widget.onTap,
      hoverColor: cs.onSurface.withValues(alpha: 0.05),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Icon(widget.icon, size: context.tpIconSizes.md, color: foreground),
          const SizedBox(width: 10),
          Expanded(child: Text(widget.label, style: styles.lg)),
        ],
      ),
    );

    final tip = widget.tooltip;
    if (tip == null || tip.isEmpty) return tile;
    return Tooltip(message: tip, child: tile);
  }
}

class _SessionSortButton extends StatelessWidget {
  const _SessionSortButton({required this.sort, required this.onChanged});

  final AppSessionSort sort;
  final ValueChanged<AppSessionSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return TpActionMenuIconAnchor(
      size: TpIconButton.kCompactSize,
      triggerBuilder: (context, controller) => TpIconButton(
        icon: Icons.sort_rounded,
        compact: true,
        size: TpIconButton.kCompactSize,
        tooltip: l10n.session.sortTooltip,
        onTap: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
      ),
      buildMenuChildren: (context, controller) {
        return [
          for (final value in AppSessionSort.menuValues)
            TpActionMenuItem(
              icon: _iconForSessionSort(value),
              label: _labelForSessionSort(value, l10n),
              trailing: sort == value
                  ? Icon(
                      Icons.check,
                      size: context.tpIconSizes.md,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.7),
                    )
                  : null,
              menuController: controller,
              onTap: () => onChanged(value),
            ),
        ];
      },
    );
  }

  static String _labelForSessionSort(
    AppSessionSort sort,
    AppLocalizations l10n,
  ) => switch (sort) {
    AppSessionSort.manual => l10n.session.sortRecentlyUpdated,
    AppSessionSort.recentlyUpdated => l10n.session.sortRecentlyUpdated,
    AppSessionSort.createdDesc => l10n.session.sortCreatedDesc,
  };

  static IconData _iconForSessionSort(AppSessionSort sort) => switch (sort) {
    AppSessionSort.manual => Icons.update_rounded,
    AppSessionSort.recentlyUpdated => Icons.update_rounded,
    AppSessionSort.createdDesc => Icons.event_rounded,
  };
}

class _EmptyConversations extends StatelessWidget {
  const _EmptyConversations({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.forum_outlined,
              size: context.tpIconSizes.md,
              color: cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: styles.smColored(cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder while the git worktree list for this workspace is still loading.
/// Avoids briefly showing a flat session list that immediately regroups.
class _SessionListSkeleton extends StatefulWidget {
  const _SessionListSkeleton();

  @override
  State<_SessionListSkeleton> createState() => _SessionListSkeletonState();
}

class _SessionListSkeletonState extends State<_SessionListSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = cs.onSurface.withValues(alpha: 0.06);
    final highlight = cs.onSurface.withValues(alpha: 0.16);
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: 6,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final widthFactor = switch (index % 3) {
          0 => 0.92,
          1 => 0.74,
          _ => 0.58,
        };
        return LayoutBuilder(
          builder: (context, constraints) {
            return AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => Container(
                height: 34,
                width: constraints.maxWidth * widthFactor,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  gradient: LinearGradient(
                    colors: [base, highlight, base],
                    stops: const [0.1, 0.5, 0.9],
                    transform: _ShimmerSlide(_controller.value),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Slides the shimmer highlight band across a bar as the controller advances.
class _ShimmerSlide extends GradientTransform {
  const _ShimmerSlide(this.t);

  final double t;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (3.0 * t - 1.5), 0, 0);
}

/// Renders one [SessionGroupSection] per manual group, bounded to a fixed
/// maxHeight with its own scroll so several expanded blocks cannot overflow
/// the column. Hidden entirely when the workspace has no groups.
class _ManualGroupsHost extends StatelessWidget {
  const _ManualGroupsHost({
    required this.workspace,
    required this.tabScopeId,
    required this.sessionSort,
    required this.highlightSessionId,
  });

  final Workspace workspace;
  final String tabScopeId;
  final AppSessionSort sessionSort;
  final String? highlightSessionId;

  @override
  Widget build(BuildContext context) {
    final groups = context.select<SessionGroupsCubit, List<SessionGroup>>(
      (c) => c.state.ready ? c.state.groups : const <SessionGroup>[],
    );
    if (groups.isEmpty) return const SizedBox.shrink();
    // A small group set should retain its natural height. Once the set is
    // large enough to need a viewport, keep the list lazy and let it consume
    // the available bounded height.
    final shrinkWrap = groups.length <= 8;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ListView.builder(
        key: const ValueKey('workspace-sidebar-manual-groups-list'),
        primary: false,
        shrinkWrap: shrinkWrap,
        padding: const EdgeInsets.only(bottom: 8),
        scrollCacheExtent: const ScrollCacheExtent.pixels(0),
        itemCount: groups.length,
        itemBuilder: (context, index) {
          final group = groups[index];
          return SessionGroupSection(
            key: ValueKey('manual-group-${group.id}'),
            group: group,
            workspace: workspace,
            tabScopeId: tabScopeId,
            sessionSort: sessionSort,
            highlightSessionId: highlightSessionId,
          );
        },
      ),
    );
  }
}
