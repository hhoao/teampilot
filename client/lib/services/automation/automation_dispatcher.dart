import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:teampilot/models/agent_identity.dart';
import 'package:collection/collection.dart';
import 'package:uuid/uuid.dart';

import '../chat/launch/session/seat_prompt_delivery.dart';
import '../chat/session/session_create_request.dart';
import '../chat/session/session_open_request.dart';
import '../chat/session/session_open_status.dart';
import '../../models/app_session.dart';
import '../../models/automation.dart';
import '../../models/cli_preset.dart';
import '../../models/simple_launch_identity.dart';
import '../../models/team_config.dart';
import '../../models/workspace.dart';
import '../../repositories/automation_repository.dart';
import '../../repositories/session_repository.dart';
import '../../services/expert_hub/expert_landing_preflight.dart';
import '../../utils/workspace/automation_launch_directory.dart';
import '../../utils/logging/logger.dart';
import 'automation_bus_gateway.dart';
import 'automation_dispatch_result.dart';
import 'automation_launch_session_binding.dart';
import 'automation_run_accounting.dart';
import 'automation_schedule_calculator.dart';
import '../../services/cli/registry/cli_tool_registry.dart';

typedef AutomationWorkspaceResolver = Workspace? Function(String workspaceId);
typedef AutomationTeamResolver = TeamProfile? Function(String teamId);
typedef AutomationSessionLookup =
    AppSession? Function(String sessionId, String workspaceId);

int _automationDefaultNowMs() => DateTime.now().millisecondsSinceEpoch;

bool _defaultAcpDefaultFor(AgentIdentityRef cli) => true;

class AutomationDispatcher {
  AutomationDispatcher({
    required AutomationRepository repository,
    required AutomationScheduleCalculator scheduleCalculator,
    required SessionRepository sessionRepository,
    required AutomationBusGateway busGateway,
    required Future<SessionOpenStatus> Function(SessionOpenRequest)
    requestOpenSession,
    required Future<SessionOpenStatus> Function(SessionCreateRequest)
    requestCreateAndOpenSession,
    required AutomationWorkspaceResolver workspaceById,
    required AutomationTeamResolver teamById,
    CliPreset? Function(String id)? resolveCliPreset,
    AutomationSessionLookup? sessionById,
    Future<void> Function(String sessionId, String title)? applySessionTitle,
    bool Function(AgentIdentityRef cli)? acpDefaultFor,
    int Function()? nowMs,
    Duration memberReadyTimeout = const Duration(seconds: 60),
    Future<T> Function<T>(String sessionId, Future<T> Function() action)?
    runDeliveryInFlight,
  }) : _repository = repository,
       _scheduleCalculator = scheduleCalculator,
       _sessionRepository = sessionRepository,
       _busGateway = busGateway,
       _requestOpenSession = requestOpenSession,
       _requestCreateAndOpenSession = requestCreateAndOpenSession,
       _workspaceById = workspaceById,
       _teamById = teamById,
       _resolveCliPreset = resolveCliPreset,
       _sessionById = sessionById,
       _applySessionTitle = applySessionTitle,
       _acpDefaultFor = acpDefaultFor ?? _defaultAcpDefaultFor,
       _nowMs = nowMs ?? _automationDefaultNowMs,
       _memberReadyTimeout = memberReadyTimeout,
       _runDeliveryInFlight = runDeliveryInFlight;

  static const _uuid = Uuid();
  static const _leadMemberId = 'team-lead';

  final AutomationRepository _repository;
  final AutomationScheduleCalculator _scheduleCalculator;
  final SessionRepository _sessionRepository;
  final AutomationBusGateway _busGateway;
  final Future<SessionOpenStatus> Function(SessionOpenRequest)
  _requestOpenSession;
  final Future<SessionOpenStatus> Function(SessionCreateRequest)
  _requestCreateAndOpenSession;
  final AutomationWorkspaceResolver _workspaceById;
  final AutomationTeamResolver _teamById;
  final CliPreset? Function(String id)? _resolveCliPreset;
  final AutomationSessionLookup? _sessionById;
  final Future<void> Function(String sessionId, String title)?
  _applySessionTitle;
  final bool Function(AgentIdentityRef cli) _acpDefaultFor;
  final int Function() _nowMs;
  final Duration _memberReadyTimeout;
  final Future<T> Function<T>(String sessionId, Future<T> Function() action)?
  _runDeliveryInFlight;

  Future<T> _inFlight<T>(String sessionId, Future<T> Function() action) {
    final run = _runDeliveryInFlight;
    if (run == null) return action();
    return run(sessionId, action);
  }

  String _resolvedSessionTitle(Automation automation) {
    final custom = automation.sessionTitle?.trim() ?? '';
    return custom.isNotEmpty ? custom : automation.name.trim();
  }

  /// Best-effort rename of a launchPrompt session that has no title yet.
  Future<void> _applyLaunchTitle(
    Automation automation,
    AppSession session,
  ) async {
    if (!automation.isLaunchPrompt) return;
    final title = _resolvedSessionTitle(automation);
    if (title.isEmpty) return;
    final apply = _applySessionTitle;
    if (apply == null) return;
    try {
      await apply(session.sessionId, title);
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[automations] session title failed ${automation.id} '
        'session=${session.sessionId}: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<AutomationDispatchResult> dispatch(
    Automation automation, {
    AutomationRunTrigger trigger = AutomationRunTrigger.scheduled,
  }) async {
    automation.validate();
    if (automation.isRunCommand) {
      throw ArgumentError(
        'runCommand automations are executed by AutomationCommandExecutor',
      );
    }
    final workspaceId = automation.workspaceId;
    final startedAtMs = _nowMs();
    final pending = _pendingRun(
      automation,
      trigger: trigger,
      startedAtMs: startedAtMs,
    );
    await _repository.upsertRun(
      workspaceId,
      pending.copyWith(status: AutomationRunStatus.dispatching),
    );

    try {
      final (finished, updated) = await _dispatchMessage(
        automation,
        pending,
        startedAtMs: startedAtMs,
      );
      await _repository.upsertRun(workspaceId, finished);
      await _repository.upsert(updated);
      return AutomationDispatchResult(run: finished, automation: updated);
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[automations] dispatch failed ${automation.id}: $error',
        error: error,
        stackTrace: stackTrace,
      );
      final failed = _finishRun(
        pending,
        AutomationRunStatus.dispatchFailed,
        startedAtMs: startedAtMs,
        error: error.toString(),
      );
      await _repository.upsertRun(workspaceId, failed);
      final updated = _advanceAutomationAfterRun(
        automation,
        lastRunAtMs: startedAtMs,
      );
      await _repository.upsert(updated);
      return AutomationDispatchResult(run: failed, automation: updated);
    }
  }

  Future<(AutomationRun, Automation)> _dispatchMessage(
    Automation automation,
    AutomationRun pending, {
    required int startedAtMs,
  }) async {
    final session = automation.isLaunchPrompt
        ? await _resolveOrCreateSession(automation)
        : await _resolveSession(automation);
    if (session == null) {
      final skipped = _finishRun(
        pending,
        AutomationRunStatus.skippedUnavailable,
        startedAtMs: startedAtMs,
        error: automation.isLaunchPrompt
            ? 'session_unavailable'
            : 'session_not_found',
      );
      final updated = _advanceAutomationAfterRun(
        automation,
        lastRunAtMs: startedAtMs,
      );
      return (skipped, updated);
    }

    await _applyLaunchTitle(automation, session);

    final memberId = automation.isScheduledMessage
        ? await _resolveLeadMemberId(session)
        : await _resolveLaunchMemberId(automation, session);
    return _inFlight(session.sessionId, () async {
      final connected = await _ensureSessionConnected(
        session,
        memberId: memberId,
      );
      if (!connected) {
        final failed = _finishRun(
          pending,
          AutomationRunStatus.dispatchFailed,
          startedAtMs: startedAtMs,
          sessionId: session.sessionId,
          error: 'member_not_ready',
        );
        final updated = _advanceAutomationAfterRun(
          automation,
          lastRunAtMs: startedAtMs,
          dispatchedSessionId: session.sessionId,
        );
        return (failed, updated);
      }

      final outcome = await _busGateway.deliverUserCommandToMember(
        session,
        memberId,
        automation.message,
      );
      if (!outcome.delivered) {
        final failed = _finishRun(
          pending,
          AutomationRunStatus.dispatchFailed,
          startedAtMs: startedAtMs,
          sessionId: session.sessionId,
          error: outcome.reason,
        );
        // The session was created/opened successfully; keep reusing it even
        // though this delivery did not land.
        final updated = _advanceAutomationAfterRun(
          automation,
          lastRunAtMs: startedAtMs,
          dispatchedSessionId: session.sessionId,
        );
        return (failed, updated);
      }
      await _repository.upsertRun(
        automation.workspaceId,
        _finishRun(
          pending,
          AutomationRunStatus.dispatched,
          startedAtMs: startedAtMs,
          sessionId: session.sessionId,
        ),
      );
      final completed = _finishRun(
        pending,
        AutomationRunStatus.completed,
        startedAtMs: startedAtMs,
        sessionId: session.sessionId,
      );
      final updated = _advanceAutomationAfterRun(
        automation,
        lastRunAtMs: startedAtMs,
        dispatchedSessionId: session.sessionId,
      );
      return (completed, updated);
    });
  }

  Future<AppSession?> _resolveSession(Automation automation) async {
    final sessionId = automation.sessionId?.trim();
    if (sessionId == null || sessionId.isEmpty) return null;

    AppSession? session = _sessionById?.call(sessionId, automation.workspaceId);
    session ??= (await _sessionRepository.loadSessionsForWorkspace(
      automation.workspaceId,
    )).where((s) => s.sessionId == sessionId).firstOrNull;
    if (session == null) return null;
    if (!automation.matchesSession(session)) return null;
    return session;
  }

  Future<AppSession?> _resolveOrCreateSession(Automation automation) async {
    if (automation.reuseSession) {
      final existing = await _resolveSession(automation);
      if (existing != null) return existing;
    }
    return _createSessionForLaunchPrompt(automation);
  }

  Future<AppSession?> _createSessionForLaunchPrompt(
    Automation automation,
  ) async {
    final workspace = _workspaceById(automation.workspaceId);
    if (workspace == null) return null;

    final resolvedTitle = _resolvedSessionTitle(automation);
    final workingDirectory = automationLaunchWorkingDirectory(
      automation,
      usesPosixPaths: _sessionRepository.storage.usesPosixPaths,
      workspace: workspace,
    );
    final plannedSessionId = _uuid.v4();
    final SessionOpenStatus status;
    if (automation.isPersonal) {
      final presetId = automation.presetId?.trim() ?? '';
      final preset = presetId.isEmpty
          ? null
          : _resolveCliPreset?.call(presetId);
      final expertKey = resolveLandingSessionExpertKey(automation.expertKey);
      final simpleIdentity = SimpleLaunchIdentity.resolve(
        preset: preset,
        presetId: presetId,
        expertKey: expertKey,
        officialProviderId: CliToolRegistry.builtIn().defaultOfficialProviderId,
      );
      final acp = _acpDefaultFor(simpleIdentity.cli);
      status = await _requestCreateAndOpenSession(
        SessionCreateRequest(
          workspace: workspace,
          isPersonal: true,
          repo: _sessionRepository,
          cli: legacyCliOf(simpleIdentity.cli),
          simpleIdentity: simpleIdentity,
          expertKey: expertKey,
          workingDirectory: workingDirectory,
          emptyDisplayTitleFallback: resolvedTitle,
          fixedSessionId: plannedSessionId,
          acp: acp,
          acpPermission: LaunchSecurityPolicy.fullAccess,
        ),
      );
    } else {
      final teamId = automation.teamId?.trim() ?? '';
      if (teamId.isEmpty) return null;
      final team = _teamById(teamId);
      if (team == null) return null;
      final member = _resolveTeamMember(team, automation.targetMemberId);
      status = await _requestCreateAndOpenSession(
        SessionCreateRequest(
          workspace: workspace,
          isPersonal: false,
          team: team,
          member: member,
          repo: _sessionRepository,
          workingDirectory: workingDirectory,
          emptyDisplayTitleFallback: resolvedTitle,
          fixedSessionId: plannedSessionId,
          seedClaudeMemberAcp: _acpDefaultFor(const AgentId('claude')),
          seedCodexMemberAcp: _acpDefaultFor(const AgentId('codex')),
          seedCursorMemberAcp: _acpDefaultFor(const AgentId('cursor')),
          seedOpencodeMemberAcp: _acpDefaultFor(const AgentId('opencode')),
          acpPermission: LaunchSecurityPolicy.fullAccess,
        ),
      );
    }
    if (status != SessionOpenStatus.opened) return null;

    final fromSnapshot = _sessionById?.call(
      plannedSessionId,
      automation.workspaceId,
    );
    if (fromSnapshot != null) return fromSnapshot;

    final sessions = await _sessionRepository.loadSessionsForWorkspace(
      automation.workspaceId,
    );
    return sessions.where((s) => s.sessionId == plannedSessionId).firstOrNull;
  }

  Future<bool> _ensureSessionConnected(
    AppSession session, {
    required String memberId,
  }) async {
    final workspace = _workspaceById(session.workspaceId);
    if (workspace == null) return false;

    final isPersonal = session.sessionTeam.trim().isEmpty;
    TeamProfile? team;
    TeamMemberConfig? member;
    if (!isPersonal) {
      team = _teamById(session.sessionTeam);
      if (team == null) return false;
      member = _resolveTeamMember(team, memberId, session: session);
    }

    final status = await _requestOpenSession(
      SessionOpenRequest(
        session: session,
        workspace: workspace,
        team: team,
        member: member,
        repo: _sessionRepository,
        connectImmediately: true,
      ),
    );
    if (status != SessionOpenStatus.opened) return false;

    // ACP seats have no PTY composer: the gateway's activation + bounded
    // readiness wait owns readiness. Gating here would wait for a runtime that
    // only that activation can create (notably a deferred mixed non-lead seat).
    if (seatUsesAcp(session, memberId)) return true;

    try {
      await _busGateway
          .ensureMemberReady(session.sessionId, memberId)
          .timeout(_memberReadyTimeout);
      return true;
    } on TimeoutException {
      return false;
    }
  }

  Future<String> _resolveLeadMemberId(AppSession session) async {
    if (session.sessionTeam.trim().isEmpty) {
      return session.sessionId;
    }
    return _leadMemberId;
  }

  Future<String> _resolveLaunchMemberId(
    Automation automation,
    AppSession session,
  ) async {
    if (session.sessionTeam.trim().isEmpty) {
      return session.sessionId;
    }
    final target = automation.targetMemberId.trim();
    return target.isEmpty ? _leadMemberId : target;
  }

  TeamMemberConfig? _resolveTeamMember(
    TeamProfile team,
    String memberId, {
    AppSession? session,
  }) {
    final members = session == null
        ? team.members
        : sessionRosterMembers(session, team);
    final trimmed = memberId.trim();
    if (trimmed.isNotEmpty) {
      final match = members.where((m) => m.id == trimmed).firstOrNull;
      if (match != null && match.isValid) return match;
    }
    final lead = members.where((m) => m.id == _leadMemberId).firstOrNull;
    if (lead != null && lead.isValid) return lead;
    return members.where((m) => m.isValid).firstOrNull;
  }

  AutomationRun _pendingRun(
    Automation automation, {
    required AutomationRunTrigger trigger,
    required int startedAtMs,
  }) {
    return AutomationRun(
      id: _uuid.v4(),
      automationId: automation.id,
      workspaceId: automation.workspaceId,
      scheduledForMs: automation.nextRunAtMs ?? startedAtMs,
      status: AutomationRunStatus.pending,
      trigger: trigger,
      startedAtMs: startedAtMs,
    );
  }

  AutomationRun _finishRun(
    AutomationRun pending,
    AutomationRunStatus status, {
    required int startedAtMs,
    String? sessionId,
    String? error,
  }) {
    return pending.copyWith(
      status: status,
      sessionId: sessionId,
      error: error,
      startedAtMs: startedAtMs,
      completedAtMs: _nowMs(),
    );
  }

  late final AutomationRunAccounting _accounting = AutomationRunAccounting(
    _scheduleCalculator,
  );

  Automation _advanceAutomationAfterRun(
    Automation automation, {
    required int lastRunAtMs,
    String? dispatchedSessionId,
  }) {
    var updated = _accounting.advance(
      automation: automation,
      lastRunAtMs: lastRunAtMs,
      nowMs: _nowMs(),
    );
    if (dispatchedSessionId != null && dispatchedSessionId.trim().isNotEmpty) {
      updated = AutomationLaunchSessionBinding.applyAfterSuccessfulDispatch(
        updated,
        sessionId: dispatchedSessionId,
      );
    }
    return updated;
  }
}
