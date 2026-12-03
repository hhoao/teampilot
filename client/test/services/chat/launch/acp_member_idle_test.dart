import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/acp/acp_chat_runtime_cubit.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/catalog/chat_data_snapshot.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/launch/session/seat_launch_config.dart';
import '../../../support/seat_launch_fixture.dart';
import 'package:teampilot/services/chat/launch/session/tab_member_materializer.dart';
import 'package:teampilot/services/chat/launch/session_launch_service.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart'
    show SessionLifecycleService;
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/stub_tab_member_materializer.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  test(
    'member attach calls onMemberIdle on the transition into idle',
    () async {
      final harness = _Harness();
      final bus = _RecordingBus();
      harness.tab.teamBus = bus;
      final session = _mixedSession();
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _memberJob(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      final cubit = harness.tab.acpRuntimes['lead'];
      expect(handled, isTrue);
      expect(cubit, isNotNull);
      expect(cubit!.state.phase, AcpChatPhase.ready);
      expect(bus.idleCalls, isEmpty);

      harness.runtime.add(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, [(memberId: 'lead', fromPtyQuietWatch: false)]);

      harness.runtime.add(
        const AcpMessageChunk(
          role: AcpRole.assistant,
          content: 'still here',
          isThought: false,
        ),
      );
      harness.runtime.add(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, hasLength(1));
      await cubit.close();
    },
  );

  test(
    'member attach calls onMemberIdle again when a later turn ends',
    () async {
      final harness = _Harness();
      final bus = _RecordingBus();
      harness.tab.teamBus = bus;
      final session = _mixedSession();
      final team = _mixedTeam();
      final member = _lead();

      await harness.service.attachMemberAcpRuntime(
        _memberJob(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      final cubit = harness.tab.acpRuntimes['lead']!;
      harness.runtime.add(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();
      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, [(memberId: 'lead', fromPtyQuietWatch: false)]);

      final accepted = cubit.sendPrompt('second turn');
      await pumpEventQueue();
      expect(accepted, isTrue);
      expect(cubit.state.inTurn, isTrue);
      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, hasLength(1));

      harness.runtime.add(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.inTurn, isFalse);
      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, [
        (memberId: 'lead', fromPtyQuietWatch: false),
        (memberId: 'lead', fromPtyQuietWatch: false),
      ]);
      await cubit.close();
    },
  );

  test('member attach ended does not call onMemberIdle', () async {
    final harness = _Harness()..runtime.armExit();
    final bus = _RecordingBus();
    harness.tab.teamBus = bus;
    final session = _mixedSession();
    final team = _mixedTeam();
    final member = _lead();

    await harness.service.attachMemberAcpRuntime(
      _memberJob(session, team, member),
      session,
      (team: team, member: member, cli: const AgentId('claude')),
    );

    final cubit = harness.tab.acpRuntimes['lead']!;
    expect(cubit.state.phase, AcpChatPhase.ready);
    harness.runtime.completeExit(1);
    await pumpEventQueue();

    expect(cubit.state.phase, AcpChatPhase.ended);
    expect(bus.idleCalls, isEmpty);
    await cubit.close();
  });

  test(
    'personal attachAcpRuntime does not call onMemberIdle when the cubit idles',
    () async {
      final harness = _Harness();
      final bus = _RecordingBus();
      harness.tab.teamBus = bus;
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('claude'),
        protocol: AgentProtocol.acp,
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'w1', createdAt: 1);

      await harness.service.attachAcpRuntime(
        SessionConnectJob(
          session: session,
          request: SessionOpenRequest(session: session, workspace: workspace),
          generation: 1,
          workspace: workspace,
          reason: LaunchReason.create,
        ),
        session,
      );

      final cubit = harness.tab.acpRuntime!;
      expect(cubit.state.phase, AcpChatPhase.ready);
      harness.runtime.add(const AcpStop(kind: AcpStopKind.endTurn));
      await pumpEventQueue();

      expect(cubit.state.phase, AcpChatPhase.idle);
      expect(bus.idleCalls, isEmpty);
      await cubit.close();
    },
  );
}

class _Harness {
  _Harness() {
    tabStore.setActiveWorkspaceId('w1');
    tabStore.registerSession(tab);
    service = SessionLaunchService(
      _Host(tabStore),
      storage: fakeHomeStorage(),
      acpRuntimeFactory: ({required logger, required tool}) => runtime,
      prepareAcpContribution: (session, workspace) async => const {},
      prepareAcpTeamConnect:
          ({
            required session,
            required team,
            required member,
            required workspace,
            required launchTarget,
            required workingDirectory,
            extraMcpServers,
            agentStatus,
          }) async {
            return (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {'ACP_TEAM_STAGING': 'mixed-lead'},
                  resume: false,
                  taskId: member.id,
                  cliTeamName: team.name,
                  memberConfigDir: '/runtime/s1/claude',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: team,
                  member: member,
                  workingDirectory: workingDirectory,
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: '',
            );
          },
      acpMemberExtraMcp: ({required session, required member}) => const {
        'teammate-bus': {'type': 'http', 'url': 'http://127.0.0.1:9/mcp'},
      },
    );
  }

  final runtime = _ControllableAcpRuntime();
  final tabStore = ChatTabStore(storage: fakeHomeStorage());
  final tab = ChatTab(
    info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
    cliTeamName: '',
  );
  late final SessionLaunchService service;
}

class _RecordingBus implements TeamBus {
  final idleCalls = <({String memberId, bool fromPtyQuietWatch})>[];

  @override
  void onMemberIdle(String memberId, {bool fromPtyQuietWatch = false}) {
    idleCalls.add((memberId: memberId, fromPtyQuietWatch: fromPtyQuietWatch));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

TeamProfile _mixedTeam() => const TeamProfile(
  id: 'team-1',
  name: 'Team',
  teamMode: TeamMode.mixed,
  members: [TeamMemberConfig(id: 'lead', name: 'Lead')],
);

TeamMemberConfig _lead() =>
    const TeamMemberConfig(id: 'lead', name: 'Lead', cli: AgentId('claude'));

AppSession _mixedSession() => AppSession(
  sessionId: 's1',
  workspaceId: 'w1',
  sessionTeam: 'team-1',
  members: [
    SessionMemberBinding(
      rosterMemberId: 'lead',
      taskId: 'task-lead',
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
    ),
  ],
  memberTargets: const {'lead': 'local'},
  createdAt: 1,
);

SessionConnectJob _memberJob(
  AppSession session,
  TeamProfile team,
  TeamMemberConfig member,
) {
  final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
  return SessionConnectJob(
    session: session,
    request: SessionOpenRequest(
      session: session,
      workspace: workspace,
      team: team,
      member: member,
    ),
    generation: 1,
    workspace: workspace,
    team: team,
    member: member,
    reason: LaunchReason.create,
  );
}

class _FakeLifecycle implements SessionLifecycleService {
  @override
  RuntimeTarget launchWorkTarget(
    WorkspaceLaunchContext ctx, {
    String? memberId,
  }) => RuntimeTarget.local();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host implements SessionLaunchHost {
  _Host(this.tabStore)
    : memberMaterializer = stubTabMemberMaterializer(tabStore);

  @override
  final ChatTabStore tabStore;

  @override
  final TabMemberMaterializer memberMaterializer;

  @override
  SessionLifecycleService get lifecycle => _FakeLifecycle();

  @override
  bool get isClosed => false;

  @override
  ChatSessionShellFactory get shellFactory => ChatSessionShellFactory(
    executionCapabilities: AgentCatalog.instance.executionCapabilities,
    executableResolver: () => '/usr/bin/claude',
  );

  @override
  AgentCapabilityCatalog get cliRegistry => AgentCatalog.instance;

  @override
  ChatDataSnapshot stateSnapshot() => const ChatDataSnapshot(
    workspaces: [],
    sessions: [],
    visibleWorkspaces: [],
    visibleSessions: [],
  );

  @override
  void updateTabRunning(String tabId) {}

  @override
  void finishSessionConnect(String sessionId) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter || invocation.isSetter) return null;
    return super.noSuchMethod(invocation);
  }

  @override
  AgentExecutionCapabilities get executionCapabilities =>
      AgentCatalog.instance.executionCapabilities;
}

class _ControllableAcpRuntime implements AcpSessionRuntimeApi {
  final updatesController = StreamController<AcpSessionUpdate>.broadcast();
  Completer<int>? _agentExit;
  var started = false;

  void add(AcpSessionUpdate update) => updatesController.add(update);

  void armExit() => _agentExit = Completer<int>();

  void completeExit(int code) => _agentExit?.complete(code);

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
    started = true;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {}

  @override
  bool get isStarted => started;

  @override
  String get sessionId => 'acp-session-1';

  @override
  Future<void> prompt(String text) async {}

  @override
  Stream<AcpSessionUpdate> get updates => updatesController.stream;

  @override
  Stream<AgentPermissionRequest> get permissionRequests => const Stream.empty();

  @override
  Stream<AcpPendingClientRequest> get clientRequests => const Stream.empty();

  @override
  AcpAuthNotice? get lastAuthNotice => null;

  @override
  Future<int>? get agentProcessExitCode => _agentExit?.future;

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async => reply;

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {}

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {}

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}
