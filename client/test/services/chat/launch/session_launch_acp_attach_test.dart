import 'package:acpd/acpd.dart' as acpd;
import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/services/chat/launch/session/seat_launch_config.dart';
import '../../../support/seat_launch_fixture.dart';
import 'package:teampilot/services/acp/acp_chat_strings.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/catalog/chat_data_snapshot.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/launch/session/tab_member_materializer.dart';
import 'package:teampilot/services/chat/launch/session_launch_service.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart'
    show SessionLifecycleService;
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../../support/in_memory_filesystem.dart';
import '../../../support/stub_tab_member_materializer.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  test('attachAcpRuntime requires session.cli instead of defaulting', () async {
    final tabStore = ChatTabStore(storage: fakeHomeStorage())
      ..setActiveWorkspaceId('w1');
    tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      ),
    );
    final service = SessionLaunchService(
      _Host(tabStore),
      storage: fakeHomeStorage(),
    );
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      protocol: AgentProtocol.acp,
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
    final job = SessionConnectJob(
      session: session,
      request: SessionOpenRequest(session: session, workspace: workspace),
      generation: 1,
      workspace: workspace,
      reason: LaunchReason.create,
    );

    await expectLater(
      service.attachAcpRuntime(job, session),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'ACP session requires session.cli',
        ),
      ),
    );
  });

  test(
    'attachAcpRuntime passes contributeLaunch env into the ACP spawn',
    () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('w1');
      final tab = ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      );
      tabStore.registerSession(tab);
      final runtime = _RecordingAcpRuntime();
      var contributionCalls = 0;
      final service = SessionLaunchService(
        _Host(tabStore),
        storage: fakeHomeStorage(),
        acpRuntimeFactory: ({required logger, required tool}) {
          return runtime;
        },
        prepareAcpContribution: (session, workspace) async {
          contributionCalls++;
          expect(session.sessionId, 's1');
          expect(workspace.workspaceId, 'w1');
          return const {
            'CLAUDE_CONFIG_DIR': '/runtime/s1/claude',
            'CLAUDE_CODE_NO_FLICKER': '1',
          };
        },
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('claude'),
        protocol: AgentProtocol.acp,
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
      final job = SessionConnectJob(
        session: session,
        request: SessionOpenRequest(session: session, workspace: workspace),
        generation: 1,
        workspace: workspace,
        reason: LaunchReason.create,
      );

      await service.attachAcpRuntime(job, session);

      expect(contributionCalls, 1);
      expect(runtime.started, isTrue);
      expect(runtime.baseEnv['CLAUDE_CONFIG_DIR'], '/runtime/s1/claude');
      expect(runtime.baseEnv['CLAUDE_CODE_NO_FLICKER'], '1');
      expect(tab.acpRuntime, isNotNull);
    },
  );

  test(
    'attachAcpRuntime dispatches the request first prompt before the launch replay',
    () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('w1');
      final tab = ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      );
      tabStore.registerSession(tab);
      final runtime = _RecordingAcpRuntime();
      final service = SessionLaunchService(
        _Host(tabStore),
        storage: fakeHomeStorage(),
        acpRuntimeFactory: ({required logger, required tool}) => runtime,
        prepareAcpContribution: (session, workspace) async => const {},
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('codex'),
        protocol: AgentProtocol.acp,
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
      final job = SessionConnectJob(
        session: session,
        request: SessionOpenRequest(
          session: session,
          workspace: workspace,
          firstPrompt: 'continue please',
        ),
        generation: 1,
        workspace: workspace,
        reason: LaunchReason.retry,
      );

      await service.attachAcpRuntime(job, session);
      await pumpEventQueue();

      // The prompt owns the connection as soon as the cubit exists: it was
      // dispatched by `start()` instead of waiting behind a launch reconcile.
      expect(runtime.prompts, ['continue please']);
      expect(runtime.loadHistoryCalls, 0);
      final cubit = tab.acpRuntime!;
      expect(cubit.state.inTurn, isTrue);
      expect(
        [
          for (final message in cubit.state.messages)
            if (message.role == AiRole.user)
              message.parts.whereType<AiTextPart>().map((p) => p.text).join(),
        ],
        ['continue please'],
      );
      await cubit.close();
    },
  );

  test(
    'attachAcpRuntime injects Codex ACP strings for Codex sessions',
    () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('w1');
      final tab = ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      );
      tabStore.registerSession(tab);
      AgentId? seenTool;
      final host = _Host(
        tabStore,
        acpStrings: (tool) {
          seenTool = tool;
          return const AcpChatStrings(
            launchFailedVersion: 'v',
            launchFailedAdapter: 'codex-adapter-missing',
            launchFailed: 'fail',
            turnFailed: 'turn',
            processExited: 'exit',
            notLoggedIn: 'codex-not-logged-in',
          );
        },
      );
      final service = SessionLaunchService(
        host,
        storage: fakeHomeStorage(),
        acpRuntimeFactory: ({required logger, required tool}) {
          return _RecordingAcpRuntime();
        },
        prepareAcpContribution: (session, workspace) async => const {},
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: AgentId('codex'),
        protocol: AgentProtocol.acp,
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
      final job = SessionConnectJob(
        session: session,
        request: SessionOpenRequest(session: session, workspace: workspace),
        generation: 1,
        workspace: workspace,
        reason: LaunchReason.create,
      );

      await service.attachAcpRuntime(job, session);

      expect(seenTool, const AgentId('codex'));
      expect(tab.acpRuntime, isNotNull);
    },
  );

  test('attachAcpRuntime for Codex passes contributeLaunch env', () async {
    final tabStore = ChatTabStore(storage: fakeHomeStorage())
      ..setActiveWorkspaceId('w1');
    final tab = ChatTab(
      info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
      cliTeamName: '',
    );
    tabStore.registerSession(tab);
    final runtime = _RecordingAcpRuntime();
    var contributionCalls = 0;
    final service = SessionLaunchService(
      _Host(tabStore),
      storage: fakeHomeStorage(),
      acpRuntimeFactory: ({required logger, required tool}) {
        return runtime;
      },
      prepareAcpContribution: (session, workspace) async {
        contributionCalls++;
        expect(session.sessionId, 's1');
        expect(workspace.workspaceId, 'w1');
        return const {'CODEX_HOME': '/runtime/s1/codex'};
      },
    );
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      cli: AgentId('codex'),
      protocol: AgentProtocol.acp,
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
    final job = SessionConnectJob(
      session: session,
      request: SessionOpenRequest(session: session, workspace: workspace),
      generation: 1,
      workspace: workspace,
      reason: LaunchReason.create,
    );

    await service.attachAcpRuntime(job, session);

    expect(contributionCalls, 1);
    expect(runtime.started, isTrue);
    expect(runtime.baseEnv['CODEX_HOME'], '/runtime/s1/codex');
    expect(tab.acpRuntime, isNotNull);
  });

  test('attachMemberAcpRuntime stores the mixed seat runtime', () async {
    final tabStore = ChatTabStore(storage: fakeHomeStorage())
      ..setActiveWorkspaceId('w1');
    final tab = ChatTab(
      info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
      cliTeamName: '',
    );
    tabStore.registerSession(tab);
    final runtime = _RecordingAcpRuntime();
    // The staged team launch context supplies this cwd; it must exist for the
    // local ACP preflight.
    final fs = InMemoryFilesystem()
      ..directories.add('/from-team-prepare');
    Map<String, Map<String, Object?>>? seenExtra;
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      teamMode: TeamMode.mixed,
      members: const [TeamMemberConfig(id: 'lead', name: 'Lead')],
    );
    final member = const TeamMemberConfig(
      id: 'lead',
      name: 'Lead',
      cli: AgentId('claude'),
    );
    final service = SessionLaunchService(
      _Host(tabStore),
      storage: fakeHomeStorage(filesystem: fs),
      acpRuntimeFactory: ({required logger, required tool}) => runtime,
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
            seenExtra = extraMcpServers;
            expect(launchTarget.kind, RuntimeKind.local);
            return (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {'ACP_TEAM_STAGING': 'mixed-lead'},
                  resume: false,
                  taskId: 'lead',
                  cliTeamName: 'team-1',
                  memberConfigDir: '/runtime/s1/claude',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: team,
                  member: member,
                  workingDirectory: '/from-team-prepare',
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
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      sessionTeam: team.id,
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
    final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
    final job = SessionConnectJob(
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
    final handled = await service.attachMemberAcpRuntime(job, session, (
      team: team,
      member: member,
      cli: const AgentId('claude'),
    ));

    expect(handled, isTrue);
    expect(tab.acpRuntimes['lead'], isNotNull);
    expect(tab.acpRuntimes['lead']!.seatMemberId, 'lead');
    expect(tab.acpRuntime, isNull);
    expect(seenExtra?.containsKey('teammate-bus'), isTrue);
    expect(runtime.started, isTrue);
    expect(runtime.workingDirectory, '/from-team-prepare');
    expect(runtime.baseEnv['ACP_TEAM_STAGING'], 'mixed-lead');
    expect(runtime.mcpServers, isNotEmpty);
    expect(
      (runtime.mcpServers.single as acpd.McpServerHttp).name,
      'teammate-bus',
    );
  });

  test(
    'attachAcpRuntime stops before spawning when the local folder is gone',
    () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('w1');
      final tab = ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      );
      tabStore.registerSession(tab);
      final runtime = _RecordingAcpRuntime();
      final service = SessionLaunchService(
        _Host(tabStore),
        storage: fakeHomeStorage(filesystem: InMemoryFilesystem()),
        acpRuntimeFactory: ({required logger, required tool}) => runtime,
        prepareAcpContribution: (session, workspace) async => const {},
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        cli: const AgentId('claude'),
        folders: const [WorkspaceFolder(path: '/gone-project')],
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
      final job = SessionConnectJob(
        session: session,
        request: SessionOpenRequest(session: session, workspace: workspace),
        generation: 1,
        workspace: workspace,
        reason: LaunchReason.create,
      );

      await service.attachAcpRuntime(job, session);

      expect(runtime.started, isFalse);
      final cubit = tab.acpRuntime!;
      expect(cubit.state.error?.message, contains('/gone-project'));
      await cubit.close();
    },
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
  _Host(this.tabStore, {this.acpStrings})
    : memberMaterializer = stubTabMemberMaterializer(tabStore);

  @override
  final ChatTabStore tabStore;

  @override
  final TabMemberMaterializer memberMaterializer;

  final AcpChatStrings? Function(AgentId)? acpStrings;

  @override
  AcpChatStrings? Function(AgentId tool)? get acpChatStrings => acpStrings;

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

class _RecordingAcpRuntime implements AcpSessionRuntimeApi, AcpHistorySyncApi {
  var started = false;
  final prompts = <String>[];
  int loadHistoryCalls = 0;
  Map<String, String> baseEnv = const {};
  String workingDirectory = '';
  List<acpd.McpServer> mcpServers = const [];
  LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess;

  @override
  Future<List<AcpSessionUpdate>> loadHistory() async {
    loadHistoryCalls++;
    return const [];
  }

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
    this.baseEnv = baseEnv;
    this.workingDirectory = workingDirectory;
    this.mcpServers = mcpServers;
    this.permissionPolicy = permissionPolicy;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    permissionPolicy = policy;
  }

  @override
  bool get isStarted => started;

  @override
  String get sessionId => 'acp-session-1';

  @override
  Future<void> prompt(String text) async => prompts.add(text);

  @override
  Stream<AcpSessionUpdate> get updates => const Stream.empty();

  @override
  Stream<AgentPermissionRequest> get permissionRequests => const Stream.empty();

  @override
  Stream<AcpPendingClientRequest> get clientRequests => const Stream.empty();

  @override
  AcpAuthNotice? get lastAuthNotice => null;

  @override
  Future<int>? get agentProcessExitCode => null;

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
