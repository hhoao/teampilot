import 'dart:async';

import 'package:ai_message_core/ai_message_core.dart';

import '../../../models/app_session.dart';
import '../../../models/landing_launch_context.dart';
import '../../../models/simple_launch_identity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/workspace.dart';
import '../../../repositories/session_repository.dart';
import '../../chat/conversation/prompt_delivery/prompt_delivery.dart';
import '../../chat/send/send_intent.dart';
import '../../chat/send/send_ports.dart';
import '../../chat/send/send_transaction.dart';
import '../../chat/send/send_transcript_probe.dart';
import '../../chat/team_generation/team_generation_session_port.dart';
import '../../../utils/logging/logger.dart';
import '../../../cubits/chat_cubit.dart';
import '../../../cubits/workbench/workbench_cubit.dart';

/// Flutter adapter implementing [TeamGenerationSessionPort] on top of
/// [ChatCubit] / [WorkbenchCubit] / repositories. Workflow services depend
/// only on the port; this is the sole consumer of the cubit layer.
final class CubitTeamGenerationSessionPort
    implements TeamGenerationSessionPort {
  CubitTeamGenerationSessionPort({
    required ChatCubit chatCubit,
    required WorkbenchCubit workbenchCubit,
    required SessionRepository sessionRepository,
  }) : _chatCubit = chatCubit,
       _workbenchCubit = workbenchCubit,
       _sessionRepository = sessionRepository;

  final ChatCubit _chatCubit;
  final WorkbenchCubit _workbenchCubit;
  final SessionRepository _sessionRepository;
  final _deliveryStates = <String, String>{};

  @override
  Future<SessionPortOpenResult> createBuilder({
    required Workspace workspace,
    required SimpleLaunchIdentity identity,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String workflowId,
    required String fixedSessionId,
    required String expertKey,
    String emptyDisplayTitleFallback = 'Team Builder',
    bool preserveWorkbenchView = false,
    bool scheduleConnect = true,
  }) async {
    final status = await _openSession(
      workspace: workspace,
      isPersonal: true,
      identity: identity,
      workingDirectory: workingDirectoryPath,
      purpose: SessionPurpose.teamGeneration,
      workflowId: workflowId,
      fixedSessionId: fixedSessionId,
      expertKey: expertKey,
      emptyDisplayTitleFallback: emptyDisplayTitleFallback,
      preserveWorkbenchView: preserveWorkbenchView,
      scheduleConnect: scheduleConnect,
    );
    return SessionPortOpenResult(
      status: status.name,
      sessionId: fixedSessionId,
    );
  }

  @override
  Future<SessionPortOpenResult> createDestination({
    required Workspace workspace,
    required TeamProfile team,
    required String projectFolderPath,
    required String workingDirectoryPath,
    required String fixedSessionId,
  }) async {
    final status = await _openSession(
      workspace: workspace,
      isPersonal: false,
      team: team,
      workingDirectory: workingDirectoryPath,
      purpose: SessionPurpose.normal,
      fixedSessionId: fixedSessionId,
      initialDisplayTitle: team.name,
      preserveWorkbenchView: false,
    );
    return SessionPortOpenResult(
      status: status.name,
      sessionId: fixedSessionId,
    );
  }

  @override
  Future<SessionPortOpenResult> open(String sessionId) async {
    final session = await sessionById(sessionId);
    if (session == null) {
      return const SessionPortOpenResult(status: 'missingSession');
    }
    final workspace = await _workspaceById(session.workspaceId);
    final status = await _chatCubit.requestOpenSession(
      SessionOpenRequest(
        session: session,
        workspace: workspace,
        repo: _sessionRepository,
        emptyDisplayTitleFallback: session.display.isEmpty
            ? 'New Chat'
            : session.display,
      ),
    );
    return SessionPortOpenResult(status: status.name, sessionId: sessionId);
  }

  Future<Workspace?> _workspaceById(String workspaceId) async {
    for (final workspace in _chatCubit.state.workspaces) {
      if (workspace.workspaceId == workspaceId) return workspace;
    }
    return null;
  }

  Future<SessionOpenStatus> _openSession({
    required Workspace workspace,
    required bool isPersonal,
    SimpleLaunchIdentity? identity,
    TeamProfile? team,
    String? workingDirectory,
    required SessionPurpose purpose,
    String workflowId = '',
    String? fixedSessionId,
    String? expertKey,
    String emptyDisplayTitleFallback = '',
    String initialDisplayTitle = '',
    required bool preserveWorkbenchView,
    bool scheduleConnect = true,
  }) {
    return _chatCubit.requestCreateAndOpenSession(
      SessionCreateRequest(
        workspace: workspace,
        isPersonal: isPersonal,
        team: team,
        member: isPersonal ? null : _teamLead(team),
        repo: _sessionRepository,
        cli: identity?.cli,
        simpleIdentity: identity,
        workingDirectory: workingDirectory,
        emptyDisplayTitleFallback: emptyDisplayTitleFallback,
        initialDisplayTitle: initialDisplayTitle,
        fixedSessionId: fixedSessionId,
        expertKey: expertKey,
        purpose: purpose,
        workflowId: workflowId,
        preserveWorkbenchView: preserveWorkbenchView,
        scheduleConnect: scheduleConnect,
      ),
    );
  }

  TeamMemberConfig? _teamLead(TeamProfile? team) {
    for (final member in team?.members ?? const <TeamMemberConfig>[]) {
      if (TeamMemberNaming.isTeamLead(member)) return member;
    }
    return team?.members.firstOrNull;
  }

  @override
  Future<void> select(String sessionId) async {
    _workbenchCubit.openSession(_workspaceIdFor(sessionId), sessionId);
  }

  @override
  Future<void> applyFirstPromptTitle(String sessionId, String firstPrompt) {
    return _chatCubit.applyFirstPromptTitle(
      sessionId,
      firstPrompt,
      allowTeamGeneration: true,
    );
  }

  String _workspaceIdFor(String sessionId) {
    for (final workspace in _chatCubit.state.workspaces) {
      for (final id in workspace.sessionIds) {
        if (id == sessionId) return workspace.workspaceId;
      }
    }
    // Fallback: the active workspace (destination creation just persisted the
    // session into it).
    return _chatCubit.tabStore.activeWorkspaceId;
  }

  @override
  Future<AppSession?> sessionById(String sessionId) async {
    for (final session in _chatCubit.state.sessions) {
      if (session.sessionId == sessionId) return session;
    }
    try {
      return await _sessionRepository.findById(sessionId);
    } on Object catch (e) {
      appLogger.w('[team-generation] sessionById failed: $e');
      return null;
    }
  }

  @override
  Future<void> waitForInputReady(
    String sessionId,
    String memberId, {
    required bool directToPty,
  }) async {
    // The materializer facade routes through the existing input-ready gate.
    await _chatCubit.memberMaterializer.ensureMemberInputReady(
      sessionId,
      memberId,
      directToPty: directToPty,
    );
  }

  @override
  Future<void> persistHistoryPending(
    String sessionId,
    String memberId,
    String text, {
    required String deliveryId,
  }) async {
    final session = await sessionById(sessionId);
    if (session == null) {
      throw StateError('team-generation history session missing: $sessionId');
    }
    _chatCubit.beginSend(
      SendIntent(
        workspaceId: session.workspaceId,
        sessionId: sessionId,
        memberId: memberId,
        text: text,
        origin: SendOrigin.landing,
        channelHint: SendChannelKind.pty,
        purpose: SessionPurpose.teamGeneration,
      ),
      _generationPorts(
        sessionId: sessionId,
        memberId: memberId,
        directToPty: true,
      ),
      id: deliveryId,
    );
  }

  SendPorts _generationPorts({
    required String sessionId,
    required String memberId,
    required bool directToPty,
  }) {
    return SendPorts(
      session: const _GenerationSendSessionPort(),
      channel: _GenerationSendChannel((tx) async {
        await _chatCubit.memberMaterializer.ensureMemberInputReady(
          sessionId,
          memberId,
          directToPty: directToPty,
        );
        final delivery = await _chatCubit.sessionRuntime
            .deliverTrackedUserCommandToMember(
              sessionId,
              memberId,
              tx.intent.text,
              deliveryId: tx.id,
            );
        _deliveryStates[tx.id] = delivery.state;
        return SendChannelResult(
          accepted:
              delivery.submitted ||
              delivery.state == PromptDeliveryState.submittedUnknown.name ||
              delivery.state == PromptDeliveryState.submitIssued.name,
        );
      }),
      transcript: SendTranscriptProbe(
        hasLanded: (tx) async {
          final seat = _chatCubit
              .podRuntime(sessionId)
              ?.history
              ?.memberSeat(sessionId: sessionId, memberId: memberId);
          return seat?.loadedMessages.any(
                (m) =>
                    m.role == AiRole.user &&
                    m.parts
                            .whereType<AiTextPart>()
                            .map((p) => p.text)
                            .join()
                            .trim() ==
                        tx.intent.text.trim(),
              ) ??
              false;
        },
      ),
    );
  }

  @override
  Future<PortDeliveryOutcome> deliverTracked(
    String sessionId,
    String memberId,
    String text, {
    required bool directToPty,
    required String deliveryId,
  }) async {
    var row = _chatCubit
        .podRuntime(sessionId)
        ?.sendStore
        ?.state
        .byId(deliveryId);
    if (row == null) {
      await persistHistoryPending(
        sessionId,
        memberId,
        text,
        deliveryId: deliveryId,
      );
      row = _chatCubit
          .podRuntime(sessionId)
          ?.sendStore
          ?.state
          .byId(deliveryId);
    }
    if (row == null) {
      return const PortDeliveryOutcome(result: 'failed');
    }
    if (row.phase == SendPhase.failed) {
      _chatCubit.retrySend(
        sessionId,
        deliveryId,
        ports: _generationPorts(
          sessionId: sessionId,
          memberId: memberId,
          directToPty: directToPty,
        ),
      );
    }
    final phase = await _chatCubit.awaitSendAccepted(sessionId, deliveryId);
    final state = _deliveryStates[deliveryId] ?? '';
    if (phase == SendPhase.accepted || phase == SendPhase.landed) {
      return PortDeliveryOutcome(result: 'submitted', deliveryState: state);
    }
    return PortDeliveryOutcome(result: 'failed', deliveryState: state);
  }

  @override
  Future<bool> deleteBuilder(String sessionId, String workflowId) async {
    try {
      final session = await sessionById(sessionId);
      if (session == null) return true;
      // Purpose guard: never delete a session that is not this workflow's
      // builder, and never the destination.
      if (session.purpose != SessionPurpose.teamGeneration ||
          session.workflowId != workflowId) {
        appLogger.w(
          '[team-generation] deleteBuilder refused: session=$sessionId '
          'purpose=${session.purpose.name} workflow=${session.workflowId}',
        );
        return false;
      }
      await _chatCubit.deleteSession(_sessionRepository, sessionId);
      return true;
    } on Object catch (e) {
      appLogger.w('[team-generation] deleteBuilder failed: $e');
      return false;
    }
  }

  @override
  Stream<PortActivity> activityStream(String sessionId) {
    // Ready = this session's pod finished launching and is not connecting.
    return _chatCubit.stream.map((_) {
      final pod = _chatCubit.podFor(sessionId);
      final ready = pod != null && !pod.phase.isLaunching;
      return PortActivity(sessionId: sessionId, readyToChat: ready);
    }).distinct();
  }
}

/// Landing kickoff text for the builder (frozen in the plan Task 13).
String buildTeamGenerationKickoff(String originalPrompt) =>
    'Build and launch the optimal TeamPilot team for the task below.\n'
    'Follow the managed Team Builder skill and use Team Composer until '
    'finalize_team_generation succeeds.\n\n'
    '$originalPrompt';

/// Landing-launch context patch after handoff (selection writer seam).
LandingLaunchContext landingContextForGeneratedTeam({
  required LandingLaunchContext previous,
  required String teamId,
}) =>
    previous.copyWith(isPersonal: false, generateLaunch: false, teamId: teamId);

final class _GenerationSendSessionPort implements SendSessionPort {
  const _GenerationSendSessionPort();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}

final class _GenerationSendChannel implements SendChannel {
  _GenerationSendChannel(this._deliver);

  final Future<SendChannelResult> Function(SendTransaction) _deliver;

  @override
  SendChannelKind get kind => SendChannelKind.pty;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) => _deliver(tx);
}
