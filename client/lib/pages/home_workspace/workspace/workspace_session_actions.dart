import '../../../services/chat/launch/session/launch_acp_policy.dart';
import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../widgets/app_toast/app_toast.dart';
import '../../../widgets/cli/agent_catalog_scope.dart';
import '../../../services/chat/launch/session/member_input_ready_wait.dart';
import '../../../cubits/chat_cubit.dart';
import '../../../cubits/cli_presets_cubit.dart';
import '../../../cubits/expert_hub_cubit.dart';
import '../../../cubits/layout_cubit.dart';
import '../../../cubits/launch_profile_cubit.dart';
import '../../../cubits/mobile_workspace_drawer.dart';
import '../../../cubits/session_preferences_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';
import '../../../cubits/workbench/workbench_tab.dart';
import '../../../cubits/worktree_cubit.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../models/failed_message_record.dart';
import '../../../models/landing_launch_context.dart';
import '../../../models/simple_launch_identity.dart';
import '../../../models/workspace.dart';
import '../../../models/app_session.dart';
import '../../../models/session_continue_overrides.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../repositories/session_repository.dart';
import '../../../services/expert_hub/expert_hub_recent_store.dart';
import '../../../services/expert_hub/expert_landing_preflight.dart';
import '../../../services/expert_hub/expert_member_resolver.dart';
import '../../../services/expert_hub/local_expert_store.dart';
import '../../../models/worktree_launch_status.dart';
import '../../../services/git/auto_worktree_launch.dart';
import '../../../services/git/auto_worktree_plan.dart';
import '../../../services/git/git_worktree_service.dart';
import '../../../services/storage/home_storage.dart';
import '../../../services/workspace/workspace_tools_scope.dart';
import '../../../utils/workspace/landing_draft_resolver.dart';
import '../../../utils/logging/logger.dart';
import '../../../utils/workspace/workspace_path_utils.dart';
import '../../../services/chat/session/chat_tab.dart';
import '../../chat/session_history_review_submit.dart';
import '../home_workspace_route.dart';
import 'acp_launch_defaults.dart';
import 'workspace_landing_prompt_delivery.dart';

const _uuid = Uuid();

void leaveWorkspaceManagementRoute(BuildContext context) {
  final current = GoRouterState.of(context).uri.toString();
  final next = HomeWorkspaceRoute.locationWithoutManage(current);
  if (current == next) return;
  context.go(next);
}

/// Dismisses the narrow-layout workspace drawer after a session navigation so
/// the conversation the user just opened (or the new-chat Landing) fills the
/// screen without an extra dismiss tap.
///
/// No-op on desktop, where the sidebar is a persistent docked pane, and in
/// isolated tests that do not mount [LayoutCubit] / [WorkbenchCubit].
void dismissMobileWorkspaceDrawerForNavigation(
  BuildContext context, {
  required String workspaceId,
}) {
  if (!(TpSidebarScope.maybeOf(context)?.isMobile ?? false)) return;
  var composeLanding = false;
  try {
    composeLanding = context.read<WorkbenchCubit>().centerLandingActive(
      workspaceId,
    );
  } on ProviderNotFoundException {
    // Isolated tests may not mount [WorkbenchCubit].
  }
  final LayoutCubit layout;
  try {
    layout = context.read<LayoutCubit>();
  } on ProviderNotFoundException {
    // Isolated tests may not mount [LayoutCubit].
    return;
  }
  if (!mobileWorkspaceDrawerOpen(
    layoutState: layout.state,
    composeLanding: composeLanding,
  )) {
    return;
  }
  layout.closeMobileWorkspaceDrawer(composeLanding: composeLanding);
}

/// Builds the [SessionOpenRequest] for opening a persisted session from the
/// sidebar / session list.
///
/// [connectImmediately] defaults to false (history review). Pass true when
/// [SessionPreferences.openExistingSessionStartsTerminal] is enabled.
SessionOpenRequest buildOpenExistingSessionRequest({
  required AppSession session,
  Workspace? workspace,
  TeamProfile? team,
  TeamMemberConfig? member,
  SessionRepository? repo,
  required String emptyDisplayTitleFallback,
  bool connectImmediately = false,
  bool? preview,
}) {
  return SessionOpenRequest(
    session: session,
    workspace: workspace,
    team: team,
    member:
        member ??
        (session.sessionTeam.trim().isEmpty
            ? null
            : _teamLead(team, session: session)),
    repo: repo,
    emptyDisplayTitleFallback: emptyDisplayTitleFallback,
    connectImmediately: connectImmediately,
    preview: preview,
  );
}

/// Best-effort rename of an untitled session from the landing prompt, before
/// connect/delivery. A title-write failure must not block the launch.
Future<void> applyLandingPromptTitleBestEffort({
  required ChatCubit chatCubit,
  required String sessionId,
  required String prompt,
}) async {
  try {
    await chatCubit.applyFirstPromptTitle(sessionId, prompt);
  } on Object catch (error, stackTrace) {
    appLogger.e(
      'applyLandingPromptTitleBestEffort',
      error: error,
      stackTrace: stackTrace,
    );
  }
}

/// Opens a persisted session in a workspace tab.
///
/// [connectImmediatelyOverride] forces the choice (duplicate flow always
/// connects immediately); null defers to the user preference.
Future<void> openWorkspaceSessionTab(
  BuildContext context,
  Workspace workspace,
  AppSession session, {
  String? tabScopeId,
  bool? connectImmediatelyOverride,
  bool? preview,
}) async {
  leaveWorkspaceManagementRoute(context);
  final isPersonal = session.sessionTeam.trim().isEmpty;
  appLogger.d(
    '[session-launch] openWorkspaceSessionTab start '
    'session=${session.sessionId} workspace=${workspace.workspaceId} '
    'personal=$isPersonal launchState=${session.launchState.name}',
  );
  final team = await _syncSessionTeam(context, session);
  if (!context.mounted) return;

  _syncWorktreeForSession(context, session);

  final chatCubit = context.read<ChatCubit>();
  final repo = context.read<SessionRepository>();
  final fallback = context.l10n.defaultNewChatSessionTitle;
  final connectImmediately =
      connectImmediatelyOverride ??
      context
          .read<SessionPreferencesCubit>()
          .state
          .preferences
          .openExistingSessionStartsTerminal;
  if (team != null) {
    unawaited(chatCubit.scheduleTeamConfigValidation(team));
  }

  final status = await chatCubit.requestOpenSession(
    buildOpenExistingSessionRequest(
      session: session,
      workspace: workspace,
      team: team,
      repo: repo,
      emptyDisplayTitleFallback: fallback,
      connectImmediately: connectImmediately,
      preview: preview,
    ),
  );
  if (!context.mounted) return;
  _handleSessionOpenStatus(
    context,
    status,
    blockedMixedMessage: context.l10n.mixed.workspaceSessionLaunchBlocked,
  );
  if (status != SessionOpenStatus.opened) return;
  dismissMobileWorkspaceDrawerForNavigation(
    context,
    workspaceId: workspace.workspaceId,
  );
}

/// [openWorkspaceSessionTab] + "Open to the Side": after the open (or
/// reuse-focus) settles, reveals the session's tab in a group beside the
/// focused one. The tab opens persistent ([SessionOpenRequest.preview] is
/// forced false) so it never replaces the focused group's current preview
/// tab — the side split can always donate it into a new group. Silently
/// returns when the workspace is not found, no workbench scope is in reach,
/// or the open was blocked (status toasts are already handled by
/// [openWorkspaceSessionTab]).
Future<void> openWorkspaceSessionTabToSide(
  BuildContext context,
  AppSession session,
) async {
  final chat = context.read<ChatCubit>();
  final workspace = chat.state.workspaces.firstWhereOrNull(
    (item) => item.workspaceId == session.workspaceId,
  );
  if (workspace == null) return;
  await openWorkspaceSessionTab(context, workspace, session, preview: false);
  if (!context.mounted) return;
  final WorkbenchCubit workbench;
  try {
    workbench = context.read<WorkbenchCubit>();
  } on ProviderNotFoundException {
    return;
  }
  final tab = WorkbenchTabId.session(session.sessionId);
  final layout = workbench.centerLayout(workspace.workspaceId);
  final hosted = layout.groups.values.any((strip) => strip.order.contains(tab));
  if (!hosted) return;
  workbench.revealTabBeside(
    workspace.workspaceId,
    tab,
    axis: Axis.horizontal,
    before: false,
  );
}

void _handleSessionOpenStatus(
  BuildContext context,
  SessionOpenStatus status, {
  required String blockedMixedMessage,
}) {
  switch (status) {
    case SessionOpenStatus.opened:
      return;
    case SessionOpenStatus.blockedMixedMemberTargets:
      AppToast.show(
        context,
        message: blockedMixedMessage,
        variant: TpToastVariant.warning,
      );
    case SessionOpenStatus.missingWorkspace:
      AppToast.show(
        context,
        message: context.l10n.session.launchMissingWorkspace,
        variant: TpToastVariant.warning,
      );
    case SessionOpenStatus.missingTeamMember:
      AppToast.show(
        context,
        message: context.l10n.session.launchMissingTeamMember,
        variant: TpToastVariant.warning,
      );
  }
}

TeamProfile? _teamProfileById(BuildContext context, String teamId) {
  final id = teamId.trim();
  if (id.isEmpty) return null;
  final profile = context.read<LaunchProfileCubit>().byId(id);
  return profile is TeamProfile ? profile : null;
}

Future<TeamProfile?> _syncSessionTeam(
  BuildContext context,
  AppSession session,
) async {
  final teamId = session.sessionTeam.trim();
  if (teamId.isEmpty) return null;
  final launchProfiles = context.read<LaunchProfileCubit>();
  final existing = launchProfiles.byId(teamId);
  if (existing is TeamProfile) {
    await launchProfiles.selectTeam(teamId, silent: true);
    return existing;
  }
  await launchProfiles.selectTeam(teamId, silent: true);
  final resolved = launchProfiles.byId(teamId);
  return resolved is TeamProfile ? resolved : null;
}

TeamMemberConfig? _teamLead(TeamProfile? team, {AppSession? session}) {
  if (team == null) return null;
  final members = session == null
      ? team.members
      : sessionRosterMembers(session, team);
  for (final member in members) {
    if (TeamMemberNaming.isTeamLead(member)) return member;
  }
  return null;
}

void _syncWorktreeForSession(BuildContext context, AppSession session) {
  try {
    context.read<WorktreeCubit>().syncCurrentForSessionPath(
      session.firstFolderPath,
    );
  } on ProviderNotFoundException {
    // Outside the workspace split pane — no worktree scope to sync.
  }
}

Future<void> createAndOpenWorkspaceConversation(
  BuildContext context,
  Workspace workspace, {
  required bool isPersonal,
  String sessionTeamId = '',
  AgentId? cli,
  String? workingDirectory,
}) async {
  // Silent create always lands on Chat (preference ignored).
  final status = await _requestCreateWorkspaceConversation(
    context,
    workspace,
    isPersonal: isPersonal,
    sessionTeamId: sessionTeamId,
    cli: cli,
    workingDirectory: workingDirectory,
    preserveWorkbenchView: true,
  );
  if (!context.mounted || status == null) return;
  _handleSessionOpenStatus(
    context,
    status,
    blockedMixedMessage: context.l10n.mixed.workspaceCreateSessionBlocked,
  );
  if (status != SessionOpenStatus.opened) return;
  // ensureTab will not override an active run/shell/file tab.
  final sessionId = context.read<ChatCubit>().activeTab?.sessionId.trim() ?? '';
  if (sessionId.isNotEmpty) {
    context.read<WorkbenchCubit>().openSession(
      workspace.workspaceId,
      sessionId,
    );
  }
}

/// Opens the Chat pane (new chat) for [tabScopeId] without closing open session tabs.
Future<void> showWorkspaceComposeLanding(
  BuildContext context,
  Workspace workspace, {
  required String tabScopeId,
  String? initialText,
  String? referencedSessionId,
}) async {
  leaveWorkspaceManagementRoute(context);
  final chat = context.read<ChatCubit>();
  if (chat.tabStore.activeWorkspaceId != tabScopeId) {
    chat.setActiveWorkspace(tabScopeId);
  }
  chat.enterNewChat(
    tabScopeId,
    initialText: initialText,
    referencedSessionId: referencedSessionId,
  );
  dismissMobileWorkspaceDrawerForNavigation(context, workspaceId: tabScopeId);
}

/// Opens the workspace Landing with a prompt that points the new conversation
/// at [session]'s persisted directory. The source session and its runtime are
/// not modified or copied; the current Landing launch configuration remains
/// the source of truth for the new conversation.
Future<void> referenceWorkspaceSession(
  BuildContext context,
  AppSession session,
) async {
  try {
    final chat = context.read<ChatCubit>();
    final fs = await context.read<SessionRepository>().fs();
    final workspace = chat.state.workspaces.firstWhereOrNull(
      (item) => item.workspaceId == session.workspaceId,
    );
    if (!context.mounted || workspace == null) {
      throw StateError('workspace not found: ${session.workspaceId}');
    }
    final path = fs.layout.sessionDir(session.workspaceId, session.sessionId);
    await showWorkspaceComposeLanding(
      context,
      workspace,
      tabScopeId: session.workspaceId,
      initialText: '审查并继续完成该会话: $path',
      referencedSessionId: session.sessionId,
    );
  } on Object catch (error, stackTrace) {
    appLogger.e(
      'referenceWorkspaceSession',
      error: error,
      stackTrace: stackTrace,
    );
    if (context.mounted) {
      AppToast.show(
        context,
        message: context.l10n.referenceConversationFailed,
        variant: TpToastVariant.error,
      );
    }
  }
}

/// Opens Chat with [worktreePath] pre-selected as the session cwd.
Future<void> showWorkspaceComposeLandingWithWorktree(
  BuildContext context,
  Workspace workspace, {
  required String tabScopeId,
  required String worktreePath,
}) async {
  final storage = context.read<HomeStorage>();
  final draft = await resolveLandingDraft(
    workspaceId: workspace.workspaceId,
    storage: storage,
  );
  if (!context.mounted) return;

  final normalizedPath = normalizeWorkspacePath(
    worktreePath,
    usesPosixPaths: storage.usesPosixPaths,
  );
  await persistLandingDraft(
    workspace.workspaceId,
    draft.copyWith(workingDirectoryPath: normalizedPath),
    storage: storage,
  );
  if (!context.mounted) return;

  try {
    context.read<WorktreeCubit>().setCurrentWorktree(normalizedPath);
  } on ProviderNotFoundException {
    // Outside the workspace split pane — draft still carries the path.
  }

  await showWorkspaceComposeLanding(context, workspace, tabScopeId: tabScopeId);
}

/// Creates a conversation from Chat, connects like automation dispatch, and
/// delivers [message] to the member PTY.
///
/// [launch] is the sole source of launch intent (preset, team, identity, mode).
///
/// Returns true only after terminal delivery completes successfully.
///
/// [onSessionOpened] fires once the session tab is staged, before the (possibly
/// minutes-long) connect + deliver phase, so hosts such as the Selection →
/// Ask AI dialog can dismiss themselves without waiting for delivery.
Future<bool> submitWorkspaceLandingMessage(
  BuildContext context,
  Workspace workspace, {
  required LandingLaunchContext launch,
  required String message,
  String? workingDirectory,
  String? expertKey,
  SessionPurpose purpose = SessionPurpose.normal,
  String workflowId = '',
  void Function(String sessionId)? onSessionOpened,
  AutoWorktreePlan? autoWorktree,
  bool autoCreateWorktree = false,
}) async {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return false;

  final chatCubit = context.read<ChatCubit>();
  final repo = context.read<SessionRepository>();
  final l10n = context.l10n;
  // Captured before any await: opening the session unmounts the landing.
  WorktreeCubit? worktreeCubit;
  try {
    worktreeCubit = context.read<WorktreeCubit>();
  } on ProviderNotFoundException {
    worktreeCubit = null;
  }
  final tools = WorkspaceToolsScope.maybeOf(context)?.tools;
  final git = tools == null
      ? null
      : GitWorktreeService.forContext(tools.context);
  final liveWorkspace = chatCubit.state.workspaces.firstWhere(
    (w) => w.workspaceId == workspace.workspaceId,
    orElse: () => workspace,
  );
  final isPersonal = launch.isPersonal;
  final sessionTeamId = isPersonal ? '' : (launch.teamId?.trim() ?? '');
  final team = isPersonal ? null : _teamProfileById(context, sessionTeamId);

  // Simple always carries a resolved expert key (selected or builtin default).
  final trimmedExpert = isPersonal
      ? resolveLandingSessionExpertKey(expertKey ?? launch.expertKey)
      : (expertKey?.trim() ?? launch.expertKey?.trim() ?? '');
  if (isPersonal) {
    final homeStorage = context.read<HomeStorage>();
    final resolved = await ExpertMemberResolver.resolveMember(
      key: trimmedExpert,
      localStore: LocalExpertStore(
        fs: homeStorage.fs,
        dirOverride: homeStorage.paths.memberHubLocalTemplatesDir,
      ),
      hubState: context.mounted ? context.read<ExpertHubCubit>().state : null,
    );
    if (!context.mounted) return false;
    if (resolved == null) {
      AppToast.show(
        context,
        message: l10n.expert.hubNotFound,
        variant: TpToastVariant.warning,
      );
      return false;
    }
  }

  final simpleIdentity = isPersonal
      ? _resolveSimpleLaunchIdentity(
          context,
          presetId: launch.presetId,
          cli: launch.cli,
          provider: launch.provider,
          model: launch.model,
          effort: launch.effort,
          expertKey: trimmedExpert,
        )
      : null;
  final switchToTerminal = shouldSwitchToTerminalAfterChatSubmit(
    context
        .read<SessionPreferencesCubit>()
        .state
        .preferences
        .chatSubmitSwitchesToTerminal,
  );
  final plannedSessionId = _uuid.v4();
  final deferConnect = autoWorktree != null || autoCreateWorktree;
  final status = await _requestCreateWorkspaceConversation(
    context,
    liveWorkspace,
    isPersonal: isPersonal,
    sessionTeamId: sessionTeamId,
    simpleIdentity: simpleIdentity,
    workingDirectory: autoWorktree?.worktreePath ?? workingDirectory,
    fixedSessionId: plannedSessionId,
    expertKey: trimmedExpert.isNotEmpty ? trimmedExpert : null,
    // Default preference keeps Chat; coordinator forces Terminal when false.
    preserveWorkbenchView: !switchToTerminal,
    purpose: purpose,
    workflowId: workflowId,
    acp: launch.acp,
    scheduleConnect: !deferConnect,
  );
  if (status == null) return false;
  if (status != SessionOpenStatus.opened) {
    if (context.mounted) {
      _handleSessionOpenStatus(
        context,
        status,
        blockedMixedMessage: l10n.mixed.workspaceCreateSessionBlocked,
      );
    }
    return false;
  }

  // Landing unmounts ChatPage while a Run tab (启动配置) may still be active;
  // ensureTab does not steal focus from run/shell/file — select explicitly.
  if (context.mounted) {
    context.read<WorkbenchCubit>().openSession(
      liveWorkspace.workspaceId,
      plannedSessionId,
    );
  }

  if (trimmedExpert.isNotEmpty && context.mounted) {
    unawaited(
      ExpertHubRecentStore(
        storage: context.read<HomeStorage>(),
      ).touch(trimmedExpert),
    );
  }

  onSessionOpened?.call(plannedSessionId);

  // Opening the session exits new-chat mode and unmounts [WorkspaceChatPane].
  // Delivery must keep going via cubits/repos captured above — not [context.mounted].

  final lookedUp = await _sessionById(
    chatCubit: chatCubit,
    repo: repo,
    sessionId: plannedSessionId,
    workspaceId: liveWorkspace.workspaceId,
  );
  // Disk persist rides the connect job, which waits until the gate proceeds.
  final staged =
      lookedUp ??
      (deferConnect
          ? chatCubit.tabStore
                .getOpenTabBySessionId(plannedSessionId)
                ?.persistedSession
          : null);
  if (staged == null) {
    appLogger.w(
      'submitWorkspaceLandingMessage: session missing after open '
      'sessionId=$plannedSessionId workspace=${liveWorkspace.workspaceId}',
    );
    return false;
  }
  final session = staged;

  // Landing inject bypasses FirstUserLineCapture (keyboard path only); rename
  // before connect so the tab title appears while the session is still launching.
  await applyLandingPromptTitleBestEffort(
    chatCubit: chatCubit,
    sessionId: session.sessionId,
    prompt: trimmed,
  );

  final memberId = await _resolveLandingMemberId(
    chatCubit: chatCubit,
    session: session,
    workspace: liveWorkspace,
    isPersonal: isPersonal,
    team: team,
  );

  // Paint the user bubble immediately (transient, memory-only) so the landing
  // window shows "message + Starting…" instead of an empty/loading history
  // pane. The real turn takes over from the runtime: ACP `sendPrompt` queues
  // its own bubble, PTY hydrates the persisted pending.
  chatCubit.beginPendingLandingPrompt(
    sessionId: session.sessionId,
    text: trimmed,
  );

  final historyMemberId = isPersonal
      ? ''
      : (_teamLead(team, session: session)?.id ?? 'team-lead');
  FailedMessageRecord? pendingRecord;
  if (shouldPersistLandingHistoryPending(
    switchToTerminal: switchToTerminal,
    session: session,
    memberId: memberId,
  )) {
    pendingRecord = await chatCubit.persistHistoryPending(
      workspaceId: liveWorkspace.workspaceId,
      sessionId: session.sessionId,
      memberId: historyMemberId,
      text: trimmed,
    );
  }

  // False when the auto-worktree gate stops the send. PTY then settles the
  // pending record; ACP has no record, so the transient bubble is the text.
  var autoWorktreeGateReleased = true;
  final delivery = chatCubit.withCancellableOperatorDelivery(session.sessionId, (
    cancelled,
  ) async {
    if (autoWorktree != null || autoCreateWorktree) {
      final capturedWorktree = worktreeCubit;
      final capturedPlan = autoWorktree;
      final gate = await runAutoWorktreeBeforeLaunch(
        enabled: true,
        plan: autoWorktree,
        fallbackDirectory: workingDirectory,
        add: (plan) {
          final service = git;
          if (service == null) {
            return Future.value(
              const WorktreeAddLog(
                ok: false,
                log: 'git executable not found on PATH',
              ),
            );
          }
          return service.addLogged(
            plan.mainRepoPath,
            plan.worktreePath,
            branch: plan.branch,
            baseRef: plan.baseOid,
          );
        },
        onStatus: (phase, log) {
          switch (phase) {
            case WorktreeLaunchPhase.creating:
              chatCubit.beginWorktreeLaunch(session.sessionId);
            case WorktreeLaunchPhase.created:
              chatCubit.completeWorktreeLaunch(session.sessionId, log: log);
            case WorktreeLaunchPhase.failed:
              chatCubit.failWorktreeLaunch(
                session.sessionId,
                log: log.isEmpty
                    ? l10n.worktree.createFailed(
                        error: 'missing main worktree HEAD',
                      )
                    : log,
              );
          }
        },
        cancelled: cancelled,
        onCreated: capturedWorktree == null || capturedPlan == null
            ? null
            : () async {
                await capturedWorktree.load(
                  capturedPlan.mainRepoPath,
                  force: true,
                );
                capturedWorktree.setCurrentWorktree(capturedPlan.worktreePath);
              },
      );
      final released = await releaseDeferredConnectAfterAutoWorktreeGate(
        gate: gate,
        sessionId: session.sessionId,
        enqueue: chatCubit.enqueueDeferredCreateConnect,
        discard: chatCubit.discardDeferredCreateConnect,
      );
      if (!released) {
        // Same settlement as operator Stop: the pending record becomes
        // retryable and this return does not toast.
        autoWorktreeGateReleased = false;
        appLogger.d(
          'submitWorkspaceLandingMessage: auto-worktree gate stopped '
          'session=${session.sessionId}',
        );
        if (pendingRecord != null) {
          await chatCubit.markHistoryPendingFailed(
            workspaceId: liveWorkspace.workspaceId,
            sessionId: session.sessionId,
            memberId: historyMemberId,
            record: pendingRecord,
          );
        }
        return false;
      }
    }
    late final bool connected;
    late final bool delivered;
    try {
      if (landingPromptUsesAcp(session, memberId)) {
        // Queue sendPrompt as soon as the cubit is attached (before
        // handshake). Waiting for connect first paints the CLI probe
        // "not logged in" row, then replaces it with the user bubble.
        // Mixed seats live on [ChatTab.acpRuntimes], not [ChatTab.acpRuntime].
        final result = await queueAcpLandingPromptDuringConnect(
          connect: _ensureLandingSessionConnected(
            chatCubit: chatCubit,
            session: session,
            memberId: memberId,
            aborted: cancelled,
          ),
          lookup: () {
            final tab = chatCubit.tabStore.getOpenTabBySessionId(
              session.sessionId,
            );
            if (tab == null) return null;
            return acpRuntimeForView(
              session: session,
              tab: tab,
              selectedMemberId: memberId,
            );
          },
          cancelled: cancelled,
          message: trimmed,
        );
        connected = result.connected;
        delivered = result.queued;
      } else {
        connected = await _ensureLandingSessionConnected(
          chatCubit: chatCubit,
          session: session,
          memberId: memberId,
          aborted: cancelled,
        );
        delivered = false;
      }
    } on Object catch (error, stackTrace) {
      if (pendingRecord != null) {
        await chatCubit.markHistoryPendingFailed(
          workspaceId: liveWorkspace.workspaceId,
          sessionId: session.sessionId,
          memberId: historyMemberId,
          record: pendingRecord,
        );
      }
      appLogger.e(
        'submitWorkspaceLandingMessage',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        AppToast.show(
          context,
          message: '${l10n.homeWorkspace.newConversation}: $error',
          variant: TpToastVariant.error,
        );
      }
      return false;
    }
    if (cancelled()) {
      // Operator pressed Stop during launch: the message must never reach the
      // CLI. Mark the pending bubble failed (retryable) and exit silently —
      // this is a user action, not an error worth a toast.
      appLogger.d(
        'submitWorkspaceLandingMessage: cancelled by operator stop '
        'session=${session.sessionId} member=$memberId connected=$connected',
      );
      if (pendingRecord != null) {
        await chatCubit.markHistoryPendingFailed(
          workspaceId: liveWorkspace.workspaceId,
          sessionId: session.sessionId,
          memberId: historyMemberId,
          record: pendingRecord,
        );
      }
      return false;
    }
    if (!connected) {
      appLogger.w(
        'submitWorkspaceLandingMessage: member not ready '
        'session=${session.sessionId} member=$memberId',
      );
      if (pendingRecord != null) {
        await chatCubit.markHistoryPendingFailed(
          workspaceId: liveWorkspace.workspaceId,
          sessionId: session.sessionId,
          memberId: historyMemberId,
          record: pendingRecord,
        );
      }
      if (context.mounted) {
        AppToast.show(
          context,
          message: l10n.homeWorkspace.newConversation,
          variant: TpToastVariant.error,
        );
      }
      return false;
    }

    if (delivered) {
      // ACP prompt already queued on the cubit during handshake.
      return true;
    }

    try {
      final tab = chatCubit.tabStore.getOpenTabBySessionId(session.sessionId);
      final ptyDelivered = await deliverWorkspaceLandingPrompt(
        session: session,
        acpRuntime: tab == null
            ? null
            : acpRuntimeForView(
                session: session,
                tab: tab,
                selectedMemberId: memberId,
              ),
        memberId: memberId,
        message: trimmed,
        ptySubmit: (sid, mid, msg) => chatCubit.sessionRuntime
            .deliverUserCommandToMember(sid, mid, msg, directToPty: true),
      );
      if (!ptyDelivered) {
        if (pendingRecord != null) {
          await chatCubit.markHistoryPendingFailed(
            workspaceId: liveWorkspace.workspaceId,
            sessionId: session.sessionId,
            memberId: historyMemberId,
            record: pendingRecord,
          );
        }
        appLogger.w(
          'submitWorkspaceLandingMessage: submit unconfirmed '
          'session=${session.sessionId} member=$memberId',
        );
        if (context.mounted) {
          AppToast.show(
            context,
            message: l10n.homeWorkspace.newConversation,
            variant: TpToastVariant.error,
          );
        }
        return false;
      }
      // Pending bubble stays until transcript reconcile — do not clear here.
      return true;
    } on Object catch (error, stackTrace) {
      if (pendingRecord != null) {
        await chatCubit.markHistoryPendingFailed(
          workspaceId: liveWorkspace.workspaceId,
          sessionId: session.sessionId,
          memberId: historyMemberId,
          record: pendingRecord,
        );
      }
      appLogger.e(
        'submitWorkspaceLandingMessage',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        AppToast.show(
          context,
          message: '${l10n.homeWorkspace.newConversation}: $error',
          variant: TpToastVariant.error,
        );
      }
      return false;
    }
  });

  // Success, failure, and Stop drop the transient bubble once a durable turn
  // or failed record exists. A stopped gate with no pending record (ACP) keeps
  // the bubble: it is the only copy of the text.
  return delivery.whenComplete(() {
    if (autoWorktreeGateReleased || pendingRecord != null) {
      chatCubit.clearPendingLandingPrompt(session.sessionId);
    }
  });
}

Future<AppSession?> _sessionById({
  required ChatCubit chatCubit,
  required SessionRepository repo,
  required String sessionId,
  required String workspaceId,
}) async {
  final fromState = chatCubit.state.sessions
      .where((s) => s.sessionId == sessionId && s.workspaceId == workspaceId)
      .firstOrNull;
  if (fromState != null && chatCubit.sessionHasDocument(sessionId)) {
    return fromState;
  }
  return repo.loadSession(workspaceId, sessionId);
}

Future<String> _resolveLandingMemberId({
  required ChatCubit chatCubit,
  required AppSession session,
  required Workspace workspace,
  required bool isPersonal,
  required TeamProfile? team,
}) async {
  if (isPersonal) {
    return session.sessionId;
  }
  final lead = _teamLead(team, session: session);
  return lead?.id ?? 'team-lead';
}

Future<bool> _ensureLandingSessionConnected({
  required ChatCubit chatCubit,
  required AppSession session,
  required String memberId,
  bool Function()? aborted,
}) async {
  // requestCreateAndOpenSession already staged the tab and scheduled async
  // persist+connect. Re-opening here races that path and can connect with the
  // provisional session (empty cliTeamName) before disk persistence finishes.
  try {
    await chatCubit.memberMaterializer.ensureMemberInputReady(
      session.sessionId,
      memberId,
      directToPty: true,
      aborted: aborted,
    );
    return true;
  } on MemberInputReadyException catch (error) {
    appLogger.w(
      'submitWorkspaceLandingMessage: '
      '${error.failure == MemberInputReadyFailure.timedOut ? 'composer wait cap' : 'composer wait dead'} '
      'session=${session.sessionId} member=$memberId',
    );
    return false;
  }
}

/// Builds the create request for a workspace conversation.
///
/// [acp] is the user's ACP preference. [SessionRepository] resolves it against
/// the launch target, so this function must not pre-resolve it. Team ACP is
/// seeded per member from the four CLI settings seeds (Claude / Codex / Cursor /
/// OpenCode), never from [acp]. Gemini ACP is inferred by session create, so it
/// needs no flag here.
SessionCreateRequest buildWorkspaceConversationCreateRequest({
  required Workspace workspace,
  required bool isPersonal,
  TeamProfile? team,
  TeamMemberConfig? member,
  SessionRepository? repo,
  AgentId? cli,
  SimpleLaunchIdentity? simpleIdentity,
  String? workingDirectory,
  String emptyDisplayTitleFallback = 'New Chat',
  String? fixedSessionId,
  String? expertKey,
  SessionContinueOverrides? continueOverrides,
  bool preserveWorkbenchView = false,
  SessionPurpose purpose = SessionPurpose.normal,
  String workflowId = '',
  bool acp = false,
  MemberAcpSeed memberAcpSeed = alwaysAcpMemberSeed,
  LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  bool scheduleConnect = true,
}) {
  return SessionCreateRequest(
    workspace: workspace,
    isPersonal: isPersonal,
    team: team,
    member: member,
    repo: repo,
    cli: cli,
    simpleIdentity: simpleIdentity,
    workingDirectory: workingDirectory,
    emptyDisplayTitleFallback: emptyDisplayTitleFallback,
    fixedSessionId: fixedSessionId,
    expertKey: expertKey,
    continueOverrides: continueOverrides,
    preserveWorkbenchView: preserveWorkbenchView,
    purpose: purpose,
    workflowId: workflowId,
    acp: isPersonal ? acp : false,
    memberAcpSeed: memberAcpSeed,
    acpPermission: acpPermission,
    scheduleConnect: scheduleConnect,
  );
}

Future<SessionOpenStatus?> _requestCreateWorkspaceConversation(
  BuildContext context,
  Workspace workspace, {
  required bool isPersonal,
  String sessionTeamId = '',
  AgentId? cli,
  SimpleLaunchIdentity? simpleIdentity,
  String? workingDirectory,
  String? fixedSessionId,
  String? expertKey,
  SessionContinueOverrides? continueOverrides,
  bool preserveWorkbenchView = false,
  SessionPurpose purpose = SessionPurpose.normal,
  String workflowId = '',
  bool acp = false,
  bool scheduleConnect = true,
}) async {
  final chatCubit = context.read<ChatCubit>();
  final repo = context.read<SessionRepository>();
  final l10n = context.l10n;
  final memberAcpSeed = (AgentId cli) =>
      readAcpDefault(context, AgentId(cli.value));
  final acpPermission = readAcpPermissionDefault(context);
  final team = isPersonal ? null : _teamProfileById(context, sessionTeamId);

  final identity = isPersonal
      ? (simpleIdentity ??
            await _resolvePersonalLaunchIdentity(
              context,
              workspace: workspace,
              cli: cli,
              expertKey: expertKey,
            ))
      : null;

  if (team != null) {
    unawaited(chatCubit.scheduleTeamConfigValidation(team));
  }

  try {
    return await chatCubit.requestCreateAndOpenSession(
      buildWorkspaceConversationCreateRequest(
        workspace: workspace,
        isPersonal: isPersonal,
        team: team,
        member: isPersonal ? null : _teamLead(team),
        repo: repo,
        cli: identity?.cli,
        simpleIdentity: identity,
        workingDirectory: workingDirectory,
        emptyDisplayTitleFallback: l10n.defaultNewChatSessionTitle,
        fixedSessionId: fixedSessionId,
        expertKey: expertKey,
        continueOverrides: continueOverrides,
        preserveWorkbenchView: preserveWorkbenchView,
        purpose: purpose,
        workflowId: workflowId,
        acp: acp,
        memberAcpSeed: memberAcpSeed,
        acpPermission: acpPermission,
        scheduleConnect: scheduleConnect,
      ),
    );
  } on Object catch (error, stackTrace) {
    appLogger.e(
      l10n.homeWorkspace.newConversation,
      error: error,
      stackTrace: stackTrace,
    );
    if (context.mounted) {
      AppToast.show(
        context,
        message: '${l10n.homeWorkspace.newConversation}: $error',
        variant: TpToastVariant.error,
      );
    }
    return null;
  }
}

/// Pins the new session's working directory to [worktreePath] (a git worktree
/// under the workspace's repo).
Future<void> createSessionInWorktree(
  BuildContext context,
  Workspace workspace, {
  required bool isPersonal,
  required String worktreePath,
  String sessionTeamId = '',
  AgentId? cli,
}) => createAndOpenWorkspaceConversation(
  context,
  workspace,
  isPersonal: isPersonal,
  sessionTeamId: sessionTeamId,
  cli: cli,
  workingDirectory: worktreePath,
);

SimpleLaunchIdentity _resolveSimpleLaunchIdentity(
  BuildContext context, {
  String? presetId,
  AgentId? cli,
  String? provider,
  String? model,
  String? effort,
  String? expertKey,
}) {
  return resolveLandingSimpleLaunchIdentity(
    presets: context.read<CliPresetsCubit>().state.presets,
    registry: AgentCatalogScope.of(context),
    presetId: presetId,
    cli: cli,
    provider: provider,
    model: model,
    effort: effort,
    expertKey: expertKey,
  );
}

Future<SimpleLaunchIdentity> _resolvePersonalLaunchIdentity(
  BuildContext context, {
  required Workspace workspace,
  AgentId? cli,
  String? expertKey,
}) async {
  final presets = context.read<CliPresetsCubit>().state.presets;
  final draft = await resolveLandingDraft(
    workspaceId: workspace.workspaceId,
    storage: context.read<HomeStorage>(),
  );
  final seeded = seedLandingDraftPresetDefault(draft, presets);
  return resolveLandingSimpleLaunchIdentity(
    presets: presets,
    registry: AgentCatalogScope.of(context),
    presetId: seeded.presetId,
    cli: cli ?? (seeded.cli),
    provider: seeded.provider,
    model: seeded.model,
    effort: seeded.effort,
    expertKey: expertKey ?? seeded.expertKey,
  );
}
