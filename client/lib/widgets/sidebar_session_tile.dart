import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:collection/collection.dart';

import '../cubits/agent_attention_cubit.dart';
import '../cubits/automation_cubit.dart';
import '../cubits/automation_state.dart';
import '../cubits/chat_cubit.dart';
import '../cubits/seat_lease_cubit.dart';
import '../cubits/session/session_pod.dart';
import '../cubits/session_groups_cubit.dart';
import '../cubits/session_remote_activity_cubit.dart';
import '../l10n/l10n_extensions.dart';
import '../models/app_session.dart';
import '../models/automation_list_scope.dart';
import '../pages/automations/automation_editor_dialog.dart';
import '../pages/automations/automations_dialog.dart';
import '../pages/home_workspace/workspace/workspace_session_actions.dart';
import '../pages/home_workspace/workspace/workspace_sidebar_row_metrics.dart';
import '../repositories/session_repository.dart';
import '../services/io/file_path_actions.dart';
import 'home_storage_scope.dart';
import '../services/storage/runtime_context.dart';
import '../utils/logging/logger.dart';
import '../utils/session/session_display_title.dart';
import '../utils/session/session_row_content.dart';
import '../utils/ui/coarse_relative_time.dart';
import '../utils/debounce/debounce.dart';
import 'app_toast/app_toast.dart';
import 'light_hover_row.dart';
import 'session_working_spinner.dart';
import 'package:shared_ui/shared_ui.dart';

/// Session row for sidebars: rename, archive, overflow menu, and context menu.
class SidebarSessionTile extends StatefulWidget {
  const SidebarSessionTile({
    required this.session,
    required this.onTap,
    this.archiveMode = false,
    this.highlightSessionId,
    this.tapThrottleKeyPrefix = 'sidebar_session',
    this.contentLeftInset = 0,
    this.index = -1,
    this.workbenchGroupLocked,
    this.onToggleWorkbenchGroupLock,
    super.key,
  });

  final AppSession session;
  final bool archiveMode;

  /// Activates / opens the session. May be async — when the row needs-you,
  /// the tile awaits this before [ChatCubit.selectMember] / Terminal jump so
  /// those land on the target tab, not the previously active one.
  final FutureOr<void> Function() onTap;

  /// When set, selection highlight follows this id instead of the default
  /// (kept-alive background workspace tabs).
  final String? highlightSessionId;

  /// Prefix for [throttledTap] keys (`{prefix}_{sessionId}`).
  final String tapThrottleKeyPrefix;
  final double contentLeftInset;

  /// Index in a parent [ReorderableListView]. When >= 0, a drag handle is shown
  /// on hover so the user can reorder sessions by dragging.
  final int index;

  /// Lock state and action for the workbench group owning this open session.
  /// Omitted for manual/archived session rows.
  final bool? workbenchGroupLocked;
  final VoidCallback? onToggleWorkbenchGroupLock;

  @override
  State<SidebarSessionTile> createState() => _SidebarSessionTileState();
}

class _SidebarSessionTileState extends State<SidebarSessionTile> {
  var _hovered = false;

  /// Keeps the overflow menu mounted while the popup is open; otherwise moving
  /// the pointer onto the overlay triggers [MouseRegion.onExit] and removes
  /// the overflow menu before a menu item can be selected.
  var _menuOpen = false;

  /// True while a duplicate round-trip is awaited; disables the duplicate
  /// menu items and blocks re-entry until the fork (or its failure) lands.
  var _duplicateInFlight = false;

  SessionRepository? _repo;
  ChatCubit? _chatCubit;
  SessionPod? _pod;
  String _podSessionId = '';
  var _sessionAutomationCount = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repo = context.read<SessionRepository>();
    final chatCubit = context.read<ChatCubit>();
    if (!identical(_chatCubit, chatCubit)) {
      _chatCubit?.podRegistry.removeListener(_onPodRegistryChanged);
      _chatCubit = chatCubit;
      chatCubit.podRegistry.addListener(_onPodRegistryChanged);
      _pod = null;
    }
    _bindPod();
    _refreshSessionAutomationCount(context.read<AutomationCubit>().state);
  }

  @override
  void didUpdateWidget(covariant SidebarSessionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.sessionId != widget.session.sessionId) {
      _pod = null;
      _bindPod();
    }
  }

  @override
  void dispose() {
    _chatCubit?.podRegistry.removeListener(_onPodRegistryChanged);
    super.dispose();
  }

  void _onPodRegistryChanged() {
    if (mounted) _bindPod(notify: true);
  }

  /// Seeds the idle runtime pod for this row outside build.
  ///
  /// The pod backs the launching spinner. Seeding it from a build-time
  /// selector created a [ChangeNotifier] (plus a registry microtask) during
  /// build, and phase reads then only refreshed on ChatCubit emits instead of
  /// the pod's own notifications. Tab teardown drops the pod from the
  /// registry, so re-resolve on registry changes as well.
  void _bindPod({bool notify = false}) {
    final chatCubit = _chatCubit;
    if (chatCubit == null) return;
    final sessionId = widget.session.sessionId;
    final current = _pod;
    if (current != null &&
        _podSessionId == sessionId &&
        identical(chatCubit.podRuntime(sessionId), current)) {
      return;
    }
    final pod = chatCubit.ensurePodRuntime(sessionId);
    if (identical(pod, current) && _podSessionId == sessionId) return;
    _podSessionId = sessionId;
    if (notify && mounted) {
      setState(() => _pod = pod);
    } else {
      _pod = pod;
    }
  }

  void _refreshSessionAutomationCount(AutomationState state) {
    final session = widget.session;
    final count = state.automations
        .where(
          (a) =>
              a.workspaceId == session.workspaceId &&
              a.sessionId == session.sessionId,
        )
        .length;
    if (count != _sessionAutomationCount && mounted) {
      setState(() => _sessionAutomationCount = count);
    }
  }

  Future<void> _executeDelete() async {
    final repo = _repo;
    final chatCubit = _chatCubit;
    if (repo == null || chatCubit == null) return;
    await chatCubit.deleteSession(repo, widget.session.sessionId);
  }

  Future<void> _closeSession() async {
    _chatCubit?.closeSessionTab(widget.session.sessionId);
  }

  /// Any open workbench tab is closable — close removes the tab (and tears
  /// the session down), independent of whether the terminal is currently
  /// running, reclaimed for idle, or exited.
  bool _sessionHasOpenTab(ChatCubit chat, String sessionId) =>
      chat.tabStore.getOpenTabBySessionId(sessionId) != null;

  /// Remote session-plane busy flag as a bool: unrelated sessions' activity
  /// deltas must not rebuild this row.
  bool _sessionRemoteBusy(BuildContext context, String sessionId) {
    try {
      return context.select<SessionRemoteActivityCubit, bool>(
        (cubit) => cubit.state.isBusy(sessionId),
      );
    } on Object {
      return false;
    }
  }

  Future<void> _confirmAndDelete(BuildContext context) async {
    final l10n = context.l10n;
    final name = sessionListDisplayTitle(widget.session, l10n);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(
              title: l10n.delete.conversation,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.delete.conversationConfirm(name: name)),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(l10n.delete.delete),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _executeDelete();
  }

  List<TpActionMenuPopupItem<String>> _contextMenuItems(
    AppLocalizations l10n,
    AppSession session, {
    required bool hasOpenTab,
    required bool pinned,
  }) {
    final items = <TpActionMenuPopupItem<String>>[
      if (!widget.archiveMode)
        TpActionMenuPopupItem(
          value: 'open_to_side',
          icon: Icons.vertical_split_outlined,
          label: l10n.session.openToSide,
        ),
      if (!widget.archiveMode &&
          hasOpenTab &&
          widget.onToggleWorkbenchGroupLock != null)
        TpActionMenuPopupItem(
          value: 'toggle_workbench_group_lock',
          icon: widget.workbenchGroupLocked == true
              ? Icons.lock_open_outlined
              : Icons.lock_outline,
          label: widget.workbenchGroupLocked == true
              ? l10n.workbenchUnlockGroup
              : l10n.workbenchLockGroup,
        ),
      TpActionMenuPopupItem(
        value: 'rename',
        icon: Icons.drive_file_rename_outline,
        label: l10n.renameConversation,
      ),
      if (session.isSimple)
        TpActionMenuPopupItem(
          value: 'duplicate',
          icon: Icons.copy_rounded,
          label: l10n.duplicateConversation,
          enabled: _duplicateEnabled(session),
        ),
      TpActionMenuPopupItem(
        value: 'pin',
        icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
        label: pinned ? l10n.unpinConversation : l10n.pinConversation,
      ),
      TpActionMenuPopupItem(
        value: 'reference',
        icon: Icons.format_quote_rounded,
        label: l10n.referenceConversation,
      ),
      ..._sessionGroupItems(session),
    ];
    if (_canOpenSessionDirectory) {
      items.add(
        TpActionMenuPopupItem(
          value: 'open_directory',
          icon: Icons.folder_open_outlined,
          label: l10n.openSessionDirectory,
        ),
      );
    }
    items.add(
      TpActionMenuPopupItem(
        value: 'schedule',
        icon: Icons.schedule_rounded,
        label: l10n.automations.sessionContextMenu,
      ),
    );
    if (_sessionAutomationCount > 0) {
      items.add(
        TpActionMenuPopupItem(
          value: 'manage_schedule',
          icon: Icons.event_repeat_rounded,
          label: l10n.automations.manageSessionContextMenu,
        ),
      );
    }
    if (widget.archiveMode) {
      items.addAll([
        TpActionMenuPopupItem(
          value: 'restore',
          icon: Icons.unarchive_outlined,
          label: l10n.restoreConversation,
        ),
        if (hasOpenTab)
          TpActionMenuPopupItem(
            value: 'close',
            icon: Icons.close,
            label: l10n.closeConversation,
          ),
        TpActionMenuPopupItem(
          value: 'delete',
          icon: Icons.delete_outline,
          label: l10n.delete.conversation,
          destructive: true,
        ),
      ]);
    } else {
      if (hasOpenTab) {
        items.add(
          TpActionMenuPopupItem(
            value: 'close',
            icon: Icons.close,
            label: l10n.closeConversation,
          ),
        );
      }
      items.add(
        TpActionMenuPopupItem(
          value: 'archive',
          icon: Icons.archive_outlined,
          label: l10n.archiveConversation,
        ),
      );
    }
    return items;
  }

  /// Tag-style group toggles from [SessionGroupsCubit]; silently omitted when
  /// the caller has no group provider (e.g. floating windows).
  List<TpActionMenuPopupItem<String>> _sessionGroupItems(AppSession session) {
    final SessionGroupsCubit cubit;
    try {
      cubit = context.read<SessionGroupsCubit>();
    } on Object {
      return const [];
    }
    final state = cubit.state;
    if (!state.ready || state.groups.isEmpty) return const [];
    final memberOf = state.groupIdsContaining(session.sessionId);
    return [
      for (final group in state.groups)
        TpActionMenuPopupItem(
          value: 'toggle_group:${group.id}',
          iconWidget: Icon(
            memberOf.contains(group.id)
                ? Icons.check_box_outlined
                : Icons.check_box_outline_blank_outlined,
            size: context.tpIconSizes.sm,
          ),
          label: group.name,
        ),
    ];
  }

  Future<void> _handleContextAction(String selected, AppSession session) async {
    final l10n = context.l10n;
    switch (selected) {
      case 'open_to_side':
        await openWorkspaceSessionTabToSide(context, session);
      case 'toggle_workbench_group_lock':
        widget.onToggleWorkbenchGroupLock?.call();
      case 'rename':
        await _showRenameDialog(context, session, l10n);
      case 'duplicate':
        await _duplicateSession(context, session, l10n);
      case 'pin':
        await _chatCubit?.toggleSessionPin(session.sessionId);
      case 'reference':
        await referenceWorkspaceSession(context, session);
      case String value when value.startsWith('toggle_group:'):
        final groupId = value.substring('toggle_group:'.length);
        final groups = context.read<SessionGroupsCubit>().state;
        final group = groups.groupById(groupId);
        if (group != null) {
          context.read<SessionGroupsCubit>().setMembership(
            groupId,
            session.sessionId,
            member: !group.containsSession(session.sessionId),
          );
        }
      case 'open_directory':
        await _openSessionDirectory(session);
      case 'schedule':
        final title = sessionListDisplayTitle(session, l10n);
        final saved = await AutomationEditorDialog.show(
          context,
          kind: AutomationEditorKind.scheduledMessage,
          workspaceId: session.workspaceId,
          sessionId: session.sessionId,
          defaultName: l10n.automations.sessionDefaultName(title: title),
        );
        if (saved != null && mounted) {
          _refreshSessionAutomationCount(context.read<AutomationCubit>().state);
        }
      case 'manage_schedule':
        await showAutomationsPanelDialog(
          context,
          listScope: AutomationListScope.session(
            session.workspaceId,
            sessionId: session.sessionId,
          ),
        );
        if (mounted) {
          _refreshSessionAutomationCount(context.read<AutomationCubit>().state);
        }
      case 'archive':
        await _chatCubit?.archiveSession(session.sessionId);
      case 'close':
        _closeSession();
      case 'restore':
        await _chatCubit?.unarchiveSession(session.sessionId);
      case 'delete':
        await _confirmAndDelete(context);
    }
  }

  bool _duplicateEnabled(AppSession session) {
    if (_duplicateInFlight) return false;
    final chat = _chatCubit;
    if (chat == null) return false;
    final tab = chat.tabStore.getOpenTabBySessionId(session.sessionId);
    return tab == null ||
        !(tab.isRunning || tab.membersPendingConnect.isNotEmpty);
  }

  Future<void> _duplicateSession(
    BuildContext context,
    AppSession session,
    AppLocalizations l10n,
  ) async {
    final chatCubit = _chatCubit;
    final repo = _repo;
    if (chatCubit == null || repo == null) return;
    if (_duplicateInFlight) return;
    final baseTitle = sessionListDisplayTitle(session, l10n);
    _duplicateInFlight = true;
    try {
      try {
        final fork = await chatCubit.duplicateSession(
          repo,
          session.sessionId,
          newDisplayTitle: '$baseTitle ${l10n.session.titleCopySuffix}',
        );
        if (!context.mounted) return;
        AppToast.show(context, message: l10n.session.duplicated);
        final workspace = context
            .read<ChatCubit>()
            .state
            .workspaces
            .firstWhereOrNull((w) => w.workspaceId == fork.workspaceId);
        if (workspace != null) {
          await openWorkspaceSessionTab(
            context,
            workspace,
            fork,
            connectImmediatelyOverride: true,
          );
        }
      } on Object catch (error, stackTrace) {
        appLogger.e('duplicateSession', error: error, stackTrace: stackTrace);
        if (context.mounted) {
          AppToast.show(
            context,
            message: l10n.session.duplicateFailed,
            variant: TpToastVariant.error,
          );
        }
      }
    } finally {
      _duplicateInFlight = false;
    }
  }

  Future<void> _showSessionContextMenuAtTap(TapDownDetails details) async {
    if (!mounted) return;

    final l10n = context.l10n;
    final session = widget.session;
    final hasOpenTab = _sessionHasOpenTab(
      context.read<ChatCubit>(),
      session.sessionId,
    );
    final menuItems = _contextMenuItems(
      l10n,
      session,
      hasOpenTab: hasOpenTab,
      pinned: _livePinned,
    );
    setState(() => _menuOpen = true);
    final selected = await showTpActionMenuAtTap<String>(
      context: context,
      tapDetails: details,
      itemCount: menuItems.length,
      children: menuItems,
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    if (selected == null) return;
    await _handleContextAction(selected, session);
  }

  void _showSessionContextMenuFromTap(TapDownDetails details) {
    unawaited(_showSessionContextMenuAtTap(details));
  }

  Future<void> _showSessionContextMenu(Offset globalPosition) async {
    if (!mounted) return;

    final l10n = context.l10n;
    final session = widget.session;
    final hasOpenTab = _sessionHasOpenTab(
      context.read<ChatCubit>(),
      session.sessionId,
    );
    final menuItems = _contextMenuItems(
      l10n,
      session,
      hasOpenTab: hasOpenTab,
      pinned: _livePinned,
    );
    setState(() => _menuOpen = true);
    final selected = await showTpActionMenu<String>(
      context: context,
      globalPosition: globalPosition,
      itemCount: menuItems.length,
      children: menuItems,
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    if (selected == null) return;
    await _handleContextAction(selected, session);
  }

  bool get _canOpenSessionDirectory => !Platform.isAndroid;

  Future<void> _openSessionDirectory(AppSession session) async {
    final home = homeStorageOf(context).context;
    final repo = _repo;
    if (repo == null) return;
    final sessionFs = await repo.fs();
    await sessionFs.ensureSessionDir(session.workspaceId, session.sessionId);
    final dir = sessionFs.sessionDir(session.workspaceId, session.sessionId);
    await FilePathActions.revealInFileManager(
      targetPath: dir,
      isDirectory: true,
      remoteFileManagerActions:
          home.mode == StorageBackendMode.wsl ||
          home.mode == StorageBackendMode.ssh,
      workContext: home,
    );
  }

  void _showSessionContextMenuAtCenter() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final center = box.localToGlobal(
      Offset(box.size.width / 2, box.size.height / 2),
    );
    unawaited(_showSessionContextMenu(center));
  }

  bool get _showSessionActions => _hovered || _menuOpen || Platform.isAndroid;

  /// Live pin flag for the pin/unpin menu entry.
  ///
  /// [widget.session] is the snapshot captured when this row was last built;
  /// the sidebar's open-session strip is deliberately not rebuilt on a pin
  /// toggle, so reading its snapshot would label the entry with the state from
  /// before the last toggle.
  bool get _livePinned => SessionRowContent.fromChatState(
    context.read<ChatCubit>().state,
    widget.session.sessionId,
  ).pinned;

  /// Activates the session via [SidebarSessionTile.onTap]; when needs-you,
  /// awaits open first so [ChatCubit.selectMember] targets the opened tab and
  /// selects the waiting seat. Stays on the Chat/History view so the user can
  /// answer AskUserQuestion cards inline; the in-chat attention banner offers a
  /// CTA to jump to Terminal when a real PTY confirmation is needed.
  Future<void> _onSessionTap() async {
    final sessionId = widget.session.sessionId;
    final waitingIds = context
        .read<AgentAttentionCubit>()
        .state
        .waitingMemberIds(sessionId);
    final open = widget.onTap();
    if (open is Future) await open;
    if (!mounted || waitingIds.isEmpty) return;
    context.read<ChatCubit>().selectMember(waitingIds.first);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final sessionId = session.sessionId;
    // Painted title/time always from live cubit — never widget.session Text source.
    final rowContent = context.select<ChatCubit, SessionRowContent>(
      (cubit) => SessionRowContent.fromChatState(cubit.state, sessionId),
    );
    final selected = widget.highlightSessionId != null
        ? widget.highlightSessionId == sessionId
        : false;
    // Working (agent turn) OR launching (pod still provisioning/connecting) —
    // both show the sidebar spinner. Pod phase comes from the ChangeNotifier;
    // busy still from ChatState.sessionActivities.
    final workingFromState = context.select<ChatCubit, bool>(
      (cubit) => cubit.state.isSessionBusy(sessionId),
    );
    final hasOpenTab = context.select<ChatCubit, bool>(
      (cubit) => _sessionHasOpenTab(cubit, sessionId),
    );
    final waiting = context.select<AgentAttentionCubit, bool>(
      (cubit) => cubit.state.sessionHasWaiting(sessionId),
    );
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final paintedTitle = rowContent.titleForPaint(l10n);

    // Leading area: shared 24×24 slot — indicator (idle) ↔ drag handle (hover).
    // Waiting (needs-you) wins over working, which wins over background work:
    // the spinner says a turn is answering (input queues behind it), the
    // breathing hourglass says the seat is parked on background work and new
    // input starts a fresh turn immediately.
    //
    // The pod phase flips connecting→running mid-call; listen to the pod
    // itself so only this 24×24 slot rebuilds, not the whole row.
    final remoteBusy = _sessionRemoteBusy(context, sessionId);
    final leaseCubit = context.read<ChatCubit>().seatLeaseCubit;
    final pod = _pod;

    Widget buildIndicator() {
      final connecting = pod?.state.phase.isLaunching ?? false;
      final working = workingFromState || connecting || remoteBusy;
      if (leaseCubit == null) {
        return _sessionIndicator(
          working: working,
          waiting: waiting,
          backgroundRunning: false,
          selected: selected,
          cs: cs,
        );
      }
      return BlocBuilder<SeatLeaseCubit, SeatLeaseState>(
        bloc: leaseCubit,
        builder: (context, leaseState) => _sessionIndicator(
          working: working,
          waiting: waiting,
          // Only once the turn is over does a held lease mean background
          // work; waiting wins anyway.
          backgroundRunning:
              !working && !waiting && leaseState.sessionHasLeases(sessionId),
          selected: selected,
          cs: cs,
        ),
      );
    }

    final Widget indicator = pod == null
        ? buildIndicator()
        : ListenableBuilder(
            listenable: pod,
            builder: (context, child) => buildIndicator(),
          );
    final Widget leadingWidget;
    if (widget.index >= 0) {
      leadingWidget = ReorderableDragStartListener(
        index: widget.index,
        child: MouseRegion(
          cursor: _hovered ? SystemMouseCursors.grab : SystemMouseCursors.basic,
          child: SizedBox(
            width: 24,
            height: 24,
            child: Stack(
              children: [
                AnimatedOpacity(
                  opacity: _showSessionActions ? 0 : 1,
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOut,
                  child: Center(child: indicator),
                ),
                AnimatedOpacity(
                  opacity: _showSessionActions ? 0.65 : 0,
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOut,
                  child: Center(
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      leadingWidget = SizedBox(
        width: 24,
        height: 24,
        child: Center(child: indicator),
      );
    }

    // Trailing: coarse relative time + pin mark (idle), or actions (hover).
    final pinned = rowContent.pinned;
    final int activityMs = rowContent.timestampMsForPaint;
    final Widget? idleTrailing =
        (!_showSessionActions && (activityMs > 0 || pinned))
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (activityMs > 0)
                _SessionCoarseRelativeTime(
                  timestampMs: activityMs,
                  selected: selected,
                ),
              if (pinned) const _SessionPinnedMark(),
            ],
          )
        : null;
    final Widget? actionTrailing = _showSessionActions
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.archiveMode) ...[
                if (hasOpenTab)
                  TpIconButton(
                    icon: Icons.close,
                    compact: true,
                    size: TpIconButton.kCompactSize,
                    tooltip: l10n.closeConversation,
                    onTap: throttledAsync(
                      'sidebar_close_session_${session.sessionId}',
                      _closeSession,
                    ),
                  ),
                TpIconButton(
                  icon: Icons.unarchive_outlined,
                  compact: true,
                  size: TpIconButton.kCompactSize,
                  tooltip: l10n.restoreConversation,
                  onTap: throttledAsync(
                    'sidebar_restore_session_${session.sessionId}',
                    () => context.read<ChatCubit>().unarchiveSession(
                      session.sessionId,
                    ),
                  ),
                ),
                TpIconButton(
                  icon: Icons.delete_outline,
                  compact: true,
                  size: TpIconButton.kCompactSize,
                  tooltip: l10n.delete.conversation,
                  color: cs.error,
                  onTap: () => unawaited(_confirmAndDelete(context)),
                ),
              ] else ...[
                if (hasOpenTab)
                  TpIconButton(
                    icon: Icons.close,
                    compact: true,
                    size: TpIconButton.kCompactSize,
                    tooltip: l10n.closeConversation,
                    onTap: throttledAsync(
                      'sidebar_close_session_${session.sessionId}',
                      _closeSession,
                    ),
                  ),
                TpIconButton(
                  icon: Icons.archive_outlined,
                  compact: true,
                  size: TpIconButton.kCompactSize,
                  tooltip: l10n.archiveConversation,
                  onTap: throttledAsync(
                    'sidebar_archive_session_${session.sessionId}',
                    () => context.read<ChatCubit>().archiveSession(
                      session.sessionId,
                    ),
                  ),
                ),
              ],
              SizedBox(
                width: TpIconButton.kDefaultSize,
                height: TpIconButton.kDefaultSize,
                child: TpActionMenuIconAnchor(
                  icon: Icon(Icons.more_horiz, size: context.tpIconSizes.md),
                  onOpen: () => setState(() => _menuOpen = true),
                  onClose: () => setState(() => _menuOpen = false),
                  // Actions run after the popover closes: use the tile's own
                  // context, never the popover builder's (that subtree is
                  // gone by the time an awaited dialog returns).
                  buildMenuChildren: (_, controller) => [
                    if (!widget.archiveMode)
                      TpActionMenuItem(
                        icon: Icons.vertical_split_outlined,
                        label: l10n.session.openToSide,
                        menuController: controller,
                        onTap: () => unawaited(
                          openWorkspaceSessionTabToSide(context, session),
                        ),
                      ),
                    if (!widget.archiveMode &&
                        hasOpenTab &&
                        widget.onToggleWorkbenchGroupLock != null)
                      TpActionMenuItem(
                        icon: widget.workbenchGroupLocked == true
                            ? Icons.lock_open_outlined
                            : Icons.lock_outline,
                        label: widget.workbenchGroupLocked == true
                            ? l10n.workbenchUnlockGroup
                            : l10n.workbenchLockGroup,
                        menuController: controller,
                        onTap: () => widget.onToggleWorkbenchGroupLock?.call(),
                      ),
                    TpActionMenuItem(
                      icon: Icons.drive_file_rename_outline,
                      label: l10n.renameConversation,
                      menuController: controller,
                      onTap: () =>
                          unawaited(_showRenameDialog(context, session, l10n)),
                    ),
                    if (session.isSimple)
                      TpActionMenuItem(
                        icon: Icons.copy_rounded,
                        label: l10n.duplicateConversation,
                        enabled: _duplicateEnabled(session),
                        menuController: controller,
                        onTap: () => unawaited(
                          _duplicateSession(context, session, l10n),
                        ),
                      ),
                    TpActionMenuItem(
                      icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      label: pinned
                          ? l10n.unpinConversation
                          : l10n.pinConversation,
                      menuController: controller,
                      onTap: () => unawaited(
                        context.read<ChatCubit>().toggleSessionPin(
                          session.sessionId,
                        ),
                      ),
                    ),
                    TpActionMenuItem(
                      icon: Icons.format_quote_rounded,
                      label: l10n.referenceConversation,
                      menuController: controller,
                      onTap: () => unawaited(
                        referenceWorkspaceSession(context, session),
                      ),
                    ),
                    if (widget.archiveMode) ...[
                      TpActionMenuItem(
                        icon: Icons.unarchive_outlined,
                        label: l10n.restoreConversation,
                        menuController: controller,
                        onTap: () => unawaited(
                          context.read<ChatCubit>().unarchiveSession(
                            session.sessionId,
                          ),
                        ),
                      ),
                      if (hasOpenTab)
                        TpActionMenuItem(
                          icon: Icons.close,
                          label: l10n.closeConversation,
                          menuController: controller,
                          onTap: () => unawaited(_closeSession()),
                        ),
                      TpActionMenuItem(
                        icon: Icons.delete_outline,
                        label: l10n.delete.conversation,
                        destructive: true,
                        menuController: controller,
                        onTap: () => unawaited(_confirmAndDelete(context)),
                      ),
                    ] else ...[
                      if (hasOpenTab)
                        TpActionMenuItem(
                          icon: Icons.close,
                          label: l10n.closeConversation,
                          menuController: controller,
                          onTap: () => unawaited(_closeSession()),
                        ),
                      TpActionMenuItem(
                        icon: Icons.archive_outlined,
                        label: l10n.archiveConversation,
                        menuController: controller,
                        onTap: () => unawaited(
                          context.read<ChatCubit>().archiveSession(
                            session.sessionId,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          )
        : null;

    final idleFill = selected ? _selectedFillColor(cs) : Colors.transparent;
    final hoverFill = selected
        ? Color.alphaBlend(
            cs.onSurface.withValues(alpha: kWorkspaceSidebarRowHoverTintAlpha),
            idleFill,
          )
        : workspaceSidebarRowHoverFill(cs);

    final Widget tile = Padding(
      padding: const EdgeInsets.only(bottom: kWorkspaceSidebarRowGap),
      child: LightHoverRow(
        expandWidth: true,
        addButtonSemantics: true,
        forceShowTrailing: _menuOpen,
        forceHover: _menuOpen,
        showTrailingOnMobile: true,
        borderRadius: BorderRadius.circular(8),
        padding: EdgeInsets.fromLTRB(8 + widget.contentLeftInset, 6, 8, 6),
        backgroundColor: idleFill,
        hoverColor: hoverFill,
        onHoverChanged: (hovered) => setState(() => _hovered = hovered),
        onTap: throttledAsync(
          '${widget.tapThrottleKeyPrefix}_${session.sessionId}',
          _onSessionTap,
        ),
        onSecondaryTapDown: _showSessionContextMenuFromTap,
        onLongPress: Theme.of(context).platform == TargetPlatform.android
            ? _showSessionContextMenuAtCenter
            : null,
        trailing: actionTrailing,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            leadingWidget,
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kWorkspaceSidebarRowMinHeight,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _titleWithTooltip(paintedTitle, cs),
                  ),
                ),
              ),
            ),
            if (idleTrailing != null) idleTrailing,
          ],
        ),
      ),
    );

    // Inside a [ReorderableListView] (index >= 0), suppress action-button
    // tooltips: any position shift reparents the row via the list's GlobalKey,
    // and a live [RawTooltip]'s global pointer route then recreates its ticker
    // on a SingleTickerProviderStateMixin ("multiple tickers were created").
    // Tooltips stay enabled in every non-reorderable context.
    final child = widget.index >= 0
        ? TooltipVisibility(visible: false, child: tile)
        : tile;
    return BlocListener<AutomationCubit, AutomationState>(
      listener: (context, state) => _refreshSessionAutomationCount(state),
      child: child,
    );
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    AppSession session,
    AppLocalizations l10n,
  ) async {
    final repo = context.read<SessionRepository>();
    final chatCubit = context.read<ChatCubit>();
    final name = await showTpTextPromptDialog(
      context,
      title: l10n.renameConversationTitle,
      initialText: sessionListDisplayTitle(session, l10n),
      labelText: l10n.conversationName,
      confirmLabel: l10n.save,
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    await chatCubit.renameSession(repo, session.sessionId, name.trim());
  }

  /// Title text, wrapped in a hover tooltip.
  ///
  /// [TpTooltip] is safe inside a [ReorderableListView]: it uses an
  /// [OverlayPortal] instead of Material's global pointer route/ticker, so the
  /// list's GlobalKey reparenting cannot trip a ticker assertion. The
  /// [TooltipVisibility] that suppresses the Material action-button tooltips
  /// on reorderable rows does not reach it, so keep the wrapper there too.
  Widget _titleWithTooltip(String title, ColorScheme cs) {
    final text = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TpTextStyles.of(context).mdColored(cs.onSurface),
    );
    return TpTooltip(message: title, child: text);
  }

  /// Leading status slot for the row. Waiting (needs-you) wins over working,
  /// which wins over background work. Background work gets the breathing
  /// hourglass, not the turn spinner: the agent is not answering, so a new
  /// message starts a fresh turn instead of queuing behind one.
  Widget _sessionIndicator({
    required bool working,
    required bool waiting,
    required bool backgroundRunning,
    required bool selected,
    required ColorScheme cs,
  }) {
    return SessionWorkingIndicator(
      working: working,
      waiting: waiting,
      backgroundRunning: backgroundRunning,
      size: 13,
      color: cs.primary,
      waitingColor: cs.tertiary,
      idleColor: (selected ? cs.primary : cs.onSurfaceVariant).withValues(
        alpha: 0.5,
      ),
    );
  }
}

/// Muted coarse relative time shown on the trailing edge when actions are hidden.
class _SessionCoarseRelativeTime extends StatelessWidget {
  const _SessionCoarseRelativeTime({
    required this.timestampMs,
    required this.selected,
  });

  final int timestampMs;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textBase = cs.onSurface;
    final label = formatCoarseRelativeTime(
      context.l10n,
      DateTime.fromMillisecondsSinceEpoch(timestampMs),
    );
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TpTextStyles.of(
          context,
        ).xsColored(textBase.withValues(alpha: 0.52)),
      ),
    );
  }
}

/// Trailing pin glyph for pinned conversations (idle state only).
class _SessionPinnedMark extends StatelessWidget {
  const _SessionPinnedMark();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Icon(
        Icons.push_pin,
        size: context.tpIconSizes.sm,
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
      ),
    );
  }
}

const _selectedFillAlpha = 0.10;

Color _selectedFillColor(ColorScheme cs) {
  return Color.alphaBlend(
    cs.primary.withValues(alpha: _selectedFillAlpha),
    cs.surfaceContainer,
  );
}
