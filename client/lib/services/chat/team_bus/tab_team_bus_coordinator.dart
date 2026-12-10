import '../../../models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../cli/preset_resolver.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'agent_node.dart';
import 'artifacts/artifact_transfer_service.dart';
import 'bus_user_line_capture.dart';
import 'chat_cubit_member_launcher.dart';
import 'mcp/teammate_bus_mcp_gateway.dart';
import 'mcp/teammate_bus_mcp_handler.dart';
import 'persistence/bus_message_log_factory.dart';
import 'roster_machine.dart';
import 'tasks/task_log_factory.dart';
import 'tasks/task_queue.dart';
import 'team_bus.dart';
import 'teammate_roster_profile.dart';
import '../../storage/home_storage.dart';
import '../../../utils/logging/logger.dart';
import '../session/chat_tab_store.dart';
import '../session/chat_tab.dart';
import 'team_bus_user_input_port.dart';

/// Mixed-mode TeamBus + MCP gateway lifecycle for a session tab.
class TabTeamBusCoordinator implements TeamBusUserInputPort {
  TabTeamBusCoordinator({
    required HomeStorage storage,
    required TeammateBusMcpGateway gateway,
    required ChatTabStore tabStore,
    required MemberMaterializer materializer,
    required List<CliPreset> Function() globalPresets,
    required RuntimeTarget Function(AppSession session, {String? memberId})
    launchWorkTarget,
    required ({String workingDirectory, List<String> addDirs}) Function(
      AppSession session,
      String memberId,
    )
    memberWorkDirs,
    SshProfile? Function(String profileId)? sshProfileById,
    void Function(String sessionId, String memberId)? onAfterTurnLatched,
    void Function(String sessionId, String memberId)? onMemberWaitEntered,
    ArtifactTransferService Function(AppSession session)?
    artifactServiceFactory,
    required AgentExecutionCapabilities executionCapabilities,
  }) : _storage = storage,
       _gateway = gateway,
       _tabStore = tabStore,
       _materializer = materializer,
       _globalPresets = globalPresets,
       _launchWorkTarget = launchWorkTarget,
       _memberWorkDirs = memberWorkDirs,
       _sshProfileById = sshProfileById,
       _onAfterTurnLatched = onAfterTurnLatched,
       _onMemberWaitEntered = onMemberWaitEntered,
       _artifactServiceFactory = artifactServiceFactory,
       _executionCapabilities = executionCapabilities;

  final HomeStorage _storage;
  final TeammateBusMcpGateway _gateway;
  final ChatTabStore _tabStore;
  final MemberMaterializer _materializer;
  final List<CliPreset> Function() _globalPresets;
  final RuntimeTarget Function(AppSession session, {String? memberId})
  _launchWorkTarget;
  final ({String workingDirectory, List<String> addDirs}) Function(
    AppSession session,
    String memberId,
  )
  _memberWorkDirs;
  final SshProfile? Function(String profileId)? _sshProfileById;
  final void Function(String sessionId, String memberId)? _onAfterTurnLatched;

  /// Mixed bus park (`wait_for_message`) — clear CLI hook attention for the seat.
  final void Function(String sessionId, String memberId)? _onMemberWaitEntered;

  /// P3d: builds the per-session cross-machine artifact transfer service. Null =
  /// the three artifact MCP tools are not advertised (single-machine / tests).
  final ArtifactTransferService Function(AppSession session)?
  _artifactServiceFactory;
  final AgentExecutionCapabilities _executionCapabilities;

  @override
  Future<void> installBusForTab(
    ChatTab tab,
    TeamProfile team,
    AppSession session,
  ) async {
    final runtimeMembers = sessionRosterMembers(session, team);
    final memberCount = runtimeMembers.length;
    appLogger.d(
      '[session-launch] installBusForTab start '
      'session=${session.sessionId} team=${team.id} '
      'teamMode=${team.teamMode.name} members=$memberCount',
    );
    // 共享任务队列仅 mixed 模式接线：纯 Claude swarm 复用 Claude 原生任务表。
    final taskQueue = team.teamMode == TeamMode.mixed
        ? TaskQueue(
            log: TaskLogFactory.forSession(
              session.workspaceId,
              session.sessionId,
              fs: _storage.fs,
              teampilotRoot: _storage.appDataRoot,
            ),
          )
        : null;
    final presets = _globalPresets();
    final forceWaitByMember = {
      for (final m in runtimeMembers)
        m.id: (() {
          final launchCli = sessionMemberLaunchCli(
            session: session,
            team: team,
            member: m,
            globalPresets: presets,
          );
          final canWait = _executionCapabilities
              .capability<TeamBehaviorCapability>(launchCli)
              ?.longBlockingWaitForMessage;
          return m.effectiveForceWaitBeforeStop(team, cliDefault: canWait);
        })(),
    };
    final bus = TeamBus(
      launcher: ChatCubitMemberLauncher(
        materializer: _materializer,
        sessionId: tab.sessionId,
      ),
      messageLog: BusMessageLogFactory.forSession(
        session.workspaceId,
        session.sessionId,
        fs: _storage.fs,
        teampilotRoot: _storage.appDataRoot,
      ),
      taskQueue: taskQueue,
      memberLoopMode: team.memberLoopMode,
      reportsIdleViaReceiveWork: (memberId) =>
          team.memberLoopMode == MemberLoopMode.read
          ? false
          : (forceWaitByMember[memberId] ?? team.forceWaitBeforeStop),
      onWaitEntered: (memberId) {
        _onMemberWaitEntered?.call(session.sessionId, memberId);
      },
    );
    final cliTeamName = session.cliTeamName;
    bus.installSessionContext(
      TeamSessionContext(
        cliTeamName: cliTeamName,
        teamId: team.id,
        teamName: team.name,
        description: team.description,
        workingDirectory: session.firstFolderPath,
        teamMode: team.teamMode.value,
        leadAgentId: TeamMemberNaming.leadAgentId(cliTeamName),
        appSessionId: session.sessionId,
        additionalPaths: session.extraFolderPaths,
      ),
    );
    for (final m in runtimeMembers) {
      final taskId = session.members
          .where((b) => b.rosterMemberId == m.id)
          .map((b) => b.taskId)
          .where((id) => id.isNotEmpty)
          .firstOrNull;
      final target = _launchWorkTarget(session, memberId: m.id);
      final profileId = target.sshProfileId ?? sshProfileIdOfId(target.id);
      final ssh = (profileId != null && profileId.isNotEmpty)
          ? _sshProfileById?.call(profileId)
          : null;
      final rosterMachine = rosterMachineFromTarget(target, profile: ssh);
      final work = _memberWorkDirs(session, m.id);
      bus.declareMember(
        AgentNode(
          profile: TeammateRosterProfile.fromMember(
            member: m,
            team: team,
            cliTeamName: cliTeamName,
            cwd: work.workingDirectory,
            taskId: taskId,
            globalPresets: presets,
            machine: rosterMachine.machine,
            machineKind: rosterMachine.machineKind,
            machineId: rosterMachine.machineId,
          ),
          lifecycle: MemberLifecycle.declared,
        ),
      );
    }
    await bus.rehydrateUnread();
    await _gateway.ensureStarted();
    final handler = TeammateBusMcpHandler(
      bus: bus,
      artifacts: _artifactServiceFactory?.call(session),
      forceWaitBeforeStop: team.forceWaitBeforeStop,
      memberLoopMode: team.memberLoopMode,
      // 成员级解析：门铃 CLI（cursor）硬关；其余跟随团队开关（默认关）。
      forceWaitForMember: (memberId) =>
          forceWaitByMember[memberId] ?? team.forceWaitBeforeStop,
    );
    final reg = _gateway.register(
      sessionId: session.sessionId,
      handler: handler,
    );
    tab.teamBus = bus;
    tab.busSessionRegistration = reg;
    appLogger.d(
      '[session-launch] installBusForTab ready '
      'session=${session.sessionId} endpoint=${_gateway.mcpEndpoint}',
    );
  }

  @override
  BusUserInputRouting? busUserInputRouting(
    ChatTab tab,
    TeamProfile team,
    TeamMemberConfig member,
  ) {
    final bus = tab.teamBus;
    if (team.teamMode != TeamMode.mixed || bus == null) return null;
    final memberId = member.id;
    final shell = tab.shells[memberId];
    return BusUserInputRouting(
      shouldIntercept: () => bus.isWaitingForMessage(memberId),
      onUserLine: (line) => bus.deliverUserCommand(memberId, line),
      isUnread: (id) => bus.isUnread(memberId, id),
      onTurnStart: () {
        shell?.activityTracker.latchTurnQuietBaseline();
        bus.markTurnStarted(memberId);
        _onAfterTurnLatched?.call(tab.sessionId, memberId);
      },
    );
  }

  TeamBus? busForSession(String sessionId) =>
      _tabStore.getOpenTabBySessionId(sessionId)?.teamBus;

  bool hasTeamBusResources(String sessionId) {
    final tab = _tabStore.getOpenTabBySessionId(sessionId);
    return tab?.teamBus != null && _gateway.isSessionRegistered(sessionId);
  }

  Uri? teammateBusMcpEndpointForSession(String sessionId) {
    if (!_gateway.isSessionRegistered(sessionId)) return null;
    return _gateway.mcpEndpoint;
  }

  Future<void> disposeSessionBus(String sessionId) async {
    await _gateway.unregister(sessionId);
  }
}
