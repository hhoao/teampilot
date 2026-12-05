import 'dart:async';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:teampilot/services/chat/session/session_connect_request.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/team_bus/bus_user_line_capture.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_activity_tracker.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_launch_controller.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_cache.dart';
import 'package:teampilot/services/chat/conversation/compose/compose_draft_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../support/post_frame_test_harness.dart';
import '../support/in_memory_filesystem.dart';
import '../support/member_acp_seed.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';

String _executable() => 'flashskyai';

void _registerTempCubitCleanup({
  required Directory tmp,
  required ChatCubit cubit,
  PostFrameTestHarness? postFrame,
}) {
  addTearDown(() async {
    if (postFrame != null) {
      await postFrame.flush();
    }
    await drainPendingAsyncWork();
    await cubit.close();
    try {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows CI may retain directory handles briefly after bus teardown.
    }
  });
}

class _FakeTerminalSession extends TerminalSession {
  _FakeTerminalSession({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        validateLaunch: false,
        parseExecutable: false,
        launchController: TerminalLaunchController(
          engine: TerminalEngine(config: TerminalConfig.defaults()),
          activityTracker: TerminalActivityTracker(),
          startupDeadline: const Duration(seconds: 5),
          confirmFallback: const Duration(milliseconds: 50),
          validateLaunch: false,
          cliName: () => 'CLI',
        ),
        fs: InMemoryFilesystem(),
      );

  var _running = false;
  var _connecting = false;
  final connectedMembers = <String>[];
  final connectedSessionTeams = <String?>[];

  @override
  bool get isRunning => _running || _connecting;

  @override
  bool get isConnecting => _connecting;

  @override
  void connect({
    required String workingDirectory,
    TuiLaunchCommand? launchCommand,
    Map<String, String>? extraEnvironment,
    void Function()? onProcessStarted,
    void Function(String message)? onProcessFailed,
    void Function()? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
    String? executableOverride,
    TerminalObservationAttach? observation,
  }) {
    _connecting = true;
    final memberId = launchCommand?.memberId;
    if (memberId != null) {
      connectedMembers.add(memberId);
    }
    connectedSessionTeams.add(launchCommand?.sessionTeam);
    _connecting = false;
    _running = true;
    onProcessStarted?.call();
  }

  @override
  void disconnect() {
    _running = false;
    _connecting = false;
  }

  @override
  void dispose() {
    _running = false;
  }
}

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  setUp(setUpTestAppStorage);
  setUp(() => composeDraftCache.clear());
  tearDown(tearDownTestAppStorage);

  group('ChatCubit team session scope', () {
    late ChatCubit cubit;

    setUp(() {
      cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _executable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
      );
    });

    tearDown(() async {
      await cubit.close();
    });

    test('visible lists mirror full data when scope is off', () {
      const workspaceId = 'p1';
      cubit.ingestWorkspaceSessionSnapshot(
        workspaces: [
          Workspace(
            workspaceId: workspaceId,
            folders: [WorkspaceFolder(path: '/a')],
            createdAt: 1,
            updatedAt: 1,
            sessionIds: ['s1'],
          ),
        ],
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: workspaceId,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'team-a',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );
      expect(cubit.state.workspaces.length, 1);
      expect(cubit.state.visibleWorkspaces, cubit.state.workspaces);
      expect(cubit.state.visibleSessions, cubit.state.sessions);
    });

    test('scope on filters sessions and workspaces by selected team id', () {
      const pA = 'p-a';
      const pB = 'p-b';
      cubit.ingestWorkspaceSessionSnapshot(
        workspaces: [
          Workspace(
            workspaceId: pA,
            folders: [WorkspaceFolder(path: '/a')],
            createdAt: 1,
            updatedAt: 1,
            sessionIds: ['s1', 's2'],
          ),
          Workspace(
            workspaceId: pB,
            folders: [WorkspaceFolder(path: '/b')],
            createdAt: 1,
            updatedAt: 1,
            sessionIds: ['s3'],
          ),
        ],
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: pA,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'tid-1',
            createdAt: 1,
            updatedAt: 1,
          ),
          AppSession(
            sessionId: 's2',
            workspaceId: pA,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'tid-2',
            createdAt: 1,
            updatedAt: 1,
          ),
          AppSession(
            sessionId: 's3',
            workspaceId: pB,
            folders: [WorkspaceFolder(path: '/b')],
            sessionTeam: 'tid-1',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );

      cubit.setTeamSessionScope(
        scopeSessionsToSelectedTeam: true,
        selectedTeamId: 'tid-1',
      );

      expect(cubit.state.sessions.length, 3);
      expect(
        cubit.state.visibleSessions.map((e) => e.sessionId).toList()..sort(),
        ['s1', 's3'],
      );
      expect(cubit.state.visibleWorkspaces.map((e) => e.workspaceId).toSet(), {
        'p-a',
        'p-b',
      });
    });

    test('scope on with no selected team shows personal sessions only', () {
      const pid = 'p1';
      cubit.ingestWorkspaceSessionSnapshot(
        workspaces: [
          Workspace(
            workspaceId: pid,
            folders: [WorkspaceFolder(path: '/a')],
            createdAt: 1,
            updatedAt: 1,
            sessionIds: ['s1'],
          ),
        ],
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: pid,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'tid',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );
      cubit.setTeamSessionScope(
        scopeSessionsToSelectedTeam: true,
        selectedTeamId: null,
      );
      expect(cubit.state.visibleSessions, isEmpty);
      expect(cubit.state.visibleWorkspaces.map((e) => e.workspaceId).toList(), [
        pid,
      ]);
    });

    test('changing scope or team id updates visible lists', () {
      const pid = 'p1';
      cubit.ingestWorkspaceSessionSnapshot(
        workspaces: [
          Workspace(
            workspaceId: pid,
            folders: [WorkspaceFolder(path: '/a')],
            createdAt: 1,
            updatedAt: 1,
            sessionIds: ['s1', 's2'],
          ),
        ],
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: pid,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'alpha',
            createdAt: 1,
            updatedAt: 1,
          ),
          AppSession(
            sessionId: 's2',
            workspaceId: pid,
            folders: [WorkspaceFolder(path: '/a')],
            sessionTeam: 'beta',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );

      cubit.setTeamSessionScope(
        scopeSessionsToSelectedTeam: true,
        selectedTeamId: 'alpha',
      );
      expect(cubit.state.visibleSessions.single.sessionId, 's1');

      cubit.setTeamSessionScope(
        scopeSessionsToSelectedTeam: true,
        selectedTeamId: 'beta',
      );
      expect(cubit.state.visibleSessions.single.sessionId, 's2');

      cubit.setTeamSessionScope(
        scopeSessionsToSelectedTeam: false,
        selectedTeamId: 'beta',
      );
      expect(cubit.state.visibleSessions.length, 2);
    });
  });

  group('connectWorkspaceSession', () {
    late Directory tmp;
    late SessionRepository repo;
    late ChatCubit cubit;
    late PostFrameTestHarness postFrame;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      setUpTestAppStorage();
      tmp = Directory(testHomeStorage.paths.basePath);
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      postFrame = PostFrameTestHarness();
      cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                _FakeTerminalSession(executable: executable),
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      await cubit.loadWorkspaceData(repo);
      cubit.setActiveWorkspace(workspace.workspaceId);
    });

    tearDown(() async {
      await postFrame.flush();
      await drainPendingAsyncWork();
      await cubit.close();
      await drainPendingAsyncWork();
      tearDownTestAppStorage();
    });

    test('materializes tab when selectedMemberId is empty', () async {
      const team = TeamProfile(
        id: 'team-a',
        name: 'A',
        members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
      );
      expect(cubit.activeTab, isNull);
      await cubit.connectWorkspaceSession(TeamSessionConnect(team));
      await postFrame.flush();
      await drainPendingAsyncWork();
      expect(cubit.tabStore.openTabs.length, 1);
      expect(cubit.tabStore.openTabs.single.selectedMemberId, 'm-lead');
    });

    test(
      'personal connect materializes first session when tabs empty',
      () async {
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp/personal-connect'),
        ]);
        await cubit.loadWorkspaceData(repo);
        cubit.setActiveWorkspace(workspace.workspaceId);
        expect(cubit.tabStore.openTabs, isEmpty);

        await cubit.connectWorkspaceSession(
          PersonalSessionConnect(workspaceId: workspace.workspaceId),
          repo: repo,
        );
        await postFrame.flush();
        await drainPendingAsyncWork();

        expect(cubit.tabStore.openTabs.length, 1);
        expect(cubit.state.sessions.single.sessionTeam, '');
      },
    );

    test('uses team cli executable for member shell', () async {
      final executables = <String>[];
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'flashskyai',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        cliExecutableResolver: (cli) =>
            cli.value == const AgentId('claude').value
            ? '/opt/bin/claude'
            : 'flashskyai',
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              executables.add(executable);
              return _FakeTerminalSession(executable: executable);
            },
        postFrameScheduler: postFrame.scheduler,
      );
      addTearDown(cubit.close);
      const team = TeamProfile(
        id: 'team-a',
        name: 'A',
        cli: AgentId('claude'),
        members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
      );

      await cubit.connectWorkspaceSession(TeamSessionConnect(team));
      await postFrame.flush();

      expect(executables, contains('/opt/bin/claude'));
    });

    test(
      'requestOpenSession stages tab and connecting before async prep completes',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_cubit_stage_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
        )).session;
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
        await cubit.loadWorkspaceData(repo);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            workspace: workspace,
            repo: repo,
          ),
        );

        expect(cubit.tabStore.openTabs, hasLength(1));
        expect(cubit.activeTab?.info.id, session.sessionId);
        expect(cubit.isSessionConnecting(session.sessionId), isTrue);
      },
    );

    test(
      'requestCreateAndOpenSession stages tab before disk persist completes',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_cubit_create_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: '/remote', targetId: 'ssh:host'),
        ]);
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
        await cubit.loadWorkspaceData(repo);

        await cubit.requestCreateAndOpenSession(
          SessionCreateRequest(
            workspace: workspace,
            isPersonal: true,
            repo: repo,
            cli: const AgentId('claude'),
          ),
        );

        expect(cubit.tabStore.openTabs, hasLength(1));
        expect(cubit.activeTab?.info.id, isNotEmpty);
        expect(cubit.isSessionConnecting(cubit.activeTab!.info.id), isTrue);
        expect(cubit.state.sessions, hasLength(1));
      },
    );

    test(
      'requestOpenSession stages team tab before async readiness check',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_team_stage_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: '/remote', targetId: 'ssh:host'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
        await cubit.loadWorkspaceData(repo);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            workspace: workspace,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );

        expect(cubit.tabStore.openTabs, hasLength(1));
        expect(cubit.activeTab?.info.id, session.sessionId);
        expect(cubit.isSessionConnecting(session.sessionId), isTrue);
      },
    );

    test(
      'openSessionTab starts all members when auto-launch enabled',
      () async {
        final fakeSessions = <_FakeTerminalSession>[];
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [
            TeamMemberConfig(id: 'm-lead', name: 'team-lead'),
            TeamMemberConfig(id: 'm-dev', name: 'developer'),
          ],
        );
        final tmp = await Directory.systemTemp.createTemp('chat_cubit_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,
          memberAcpSeed: memberAcpSeedOf({'claude': false}),

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) {
                final fake = _FakeTerminalSession(executable: executable);
                fakeSessions.add(fake);
                return fake;
              },
          postFrameScheduler: postFrame.scheduler,
          autoLaunchAllMembersOnConnect: () => true,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.tabStore.openTabs.length, 1);
        final tab = cubit.tabStore.openTabs.single;
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-lead'),
          isTrue,
        );
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
          isTrue,
        );
        expect(tab.selectedMemberId, 'm-lead');
        expect(fakeSessions, hasLength(2));
        expect(
          fakeSessions.map((shell) => shell.connectedSessionTeams.single),
          everyElement('team-a-1'),
        );
      },
    );

    test(
      'closeTabsForWorkspace counts and terminates a workspace\'s open tabs',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );
        final tmp = await Directory.systemTemp.createTemp('chat_cubit_close_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspaceA = await repo.createWorkspace([
          WorkspaceFolder(path: '/a'),
        ]);
        final workspaceB = await repo.createWorkspace([
          WorkspaceFolder(path: '/b'),
        ]);
        final sessionA = (await repo.createSession(
          workspaceA.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final sessionB = (await repo.createSession(
          workspaceB.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        // Runtime registry stamps each staged tab with the active workspace, so
        // switch the foreground workspace to match the session being opened.
        cubit.setActiveWorkspace(workspaceA.workspaceId);
        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: sessionA,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );
        cubit.setActiveWorkspace(workspaceB.workspaceId);
        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: sessionB,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.tabStore.openTabs.length, 2);
        expect(cubit.openTabCountForWorkspace(workspaceA.workspaceId), 1);
        expect(cubit.openTabCountForWorkspace(workspaceB.workspaceId), 1);
        expect(cubit.openTabCountForWorkspace('no-such-workspace'), 0);

        cubit.closeTabsForWorkspace(workspaceA.workspaceId);

        expect(cubit.tabStore.openTabs.length, 1);
        expect(cubit.openTabCountForWorkspace(workspaceA.workspaceId), 0);
        expect(cubit.openTabCountForWorkspace(workspaceB.workspaceId), 1);
      },
    );

    test('enterNewChat keeps open tabs and clears active session', () async {
      const team = TeamProfile(
        id: 'team-a',
        name: 'A',
        members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
      );
      final tmp = await Directory.systemTemp.createTemp('chat_cubit_compose_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/a'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                _FakeTerminalSession(executable: executable),
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
      final workbench = WorkbenchCubit();
      addTearDown(workbench.close);
      final bridge = WorkbenchChatBridge(workbench: workbench, chat: cubit);
      workbench.port = bridge;
      cubit.workbenchPort = bridge;
      cubit.onSessionTabOpened = bridge.onSessionTabOpened;

      cubit.setActiveWorkspace(workspace.workspaceId);
      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: team,
          member: team.members.first,
          repo: repo,
        ),
      );
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(cubit.tabStore.openTabs, hasLength(1));
      expect(workbench.centerLandingActive(workspace.workspaceId), isFalse);
      expect(
        workbench.centerActiveId(workspace.workspaceId)?.sessionId,
        session.sessionId,
      );

      // Entering new-chat routes through the port to the bar landing.
      cubit.enterNewChat(workspace.workspaceId);
      await drainPendingAsyncWork();

      expect(cubit.tabStore.openTabs, hasLength(1));
      expect(workbench.centerLandingActive(workspace.workspaceId), isTrue);
      expect(workbench.centerActiveId(workspace.workspaceId), isNull);
      expect(cubit.openTabCountForWorkspace(workspace.workspaceId), 1);

      // Re-selecting the session exits the landing.
      workbench.activate(
        workspace.workspaceId,
        WorkbenchTabId.session(session.sessionId),
      );
      await drainPendingAsyncWork();

      expect(workbench.centerLandingActive(workspace.workspaceId), isFalse);
      expect(
        workbench.centerActiveId(workspace.workspaceId)?.sessionId,
        session.sessionId,
      );
    });

    test(
      'setActiveWorkspace derives the active session from the bar',
      () async {
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
        );
        addTearDown(cubit.close);
        final workbench = WorkbenchCubit();
        addTearDown(workbench.close);
        final bridge = WorkbenchChatBridge(workbench: workbench, chat: cubit);
        workbench.port = bridge;
        cubit.workbenchPort = bridge;
        cubit.onSessionTabOpened = bridge.onSessionTabOpened;

        ChatTab tab(String id) => ChatTab(
          info: ChatTabInfo(id: id, title: id, subtitle: ''),
          cliTeamName: id,
        );

        // Workspace A: two open session tabs, bar active on the second.
        cubit.setActiveWorkspace('ws-a');
        cubit.tabStore.registerSession(tab('a-1'));
        cubit.tabStore.registerSession(tab('a-2'));
        bridge.onSessionTabOpened('ws-a', 'a-1');
        bridge.onSessionTabOpened('ws-a', 'a-2');

        // Workspace B: two open session tabs, bar active on the second.
        cubit.setActiveWorkspace('ws-b');
        cubit.tabStore.registerSession(tab('b-1'));
        cubit.tabStore.registerSession(tab('b-2'));
        bridge.onSessionTabOpened('ws-b', 'b-1');
        bridge.onSessionTabOpened('ws-b', 'b-2');

        expect(workbench.centerActiveId('ws-a')?.id, 'a-2');
        expect(workbench.centerActiveId('ws-b')?.id, 'b-2');

        // Switching to ws-b derives the active session from the bar.
        cubit.setActiveWorkspace('ws-b');
        expect(cubit.activeTab?.info.id, 'b-2');

        // Switching back to ws-a derives the active session from the bar.
        cubit.setActiveWorkspace('ws-a');
        expect(cubit.activeTab?.info.id, 'a-2');
      },
    );

    test(
      'deleteSession of the active open tab enters new-chat landing',
      () async {
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_delete_active_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/a'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
        final workbench = WorkbenchCubit();
        addTearDown(workbench.close);
        final bridge = WorkbenchChatBridge(workbench: workbench, chat: cubit);
        workbench.port = bridge;
        cubit.workbenchPort = bridge;
        cubit.onSessionTabOpened = bridge.onSessionTabOpened;

        await cubit.loadWorkspaceData(repo);
        cubit.setActiveWorkspace(workspace.workspaceId);
        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.tabStore.openTabs, hasLength(1));
        expect(workbench.centerLandingActive(workspace.workspaceId), isFalse);
        expect(
          workbench.centerActiveId(workspace.workspaceId)?.sessionId,
          session.sessionId,
        );

        await cubit.deleteSession(repo, session.sessionId);
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.tabStore.openTabs, isEmpty);
        // Closing the last center tab returns the workspace to landing.
        expect(workbench.centerLandingActive(workspace.workspaceId), isTrue);
        expect(workbench.centerActiveId(workspace.workspaceId), isNull);
        expect(
          cubit.state.sessions.any((s) => s.sessionId == session.sessionId),
          isFalse,
        );
      },
    );

    test('deleteSession removes the persisted session compose draft', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_draft_clear_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/a'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: '',
        rosterMembers: const [],
      )).session;
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                _FakeTerminalSession(executable: executable),
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      await cubit.loadWorkspaceData(repo);
      final removed = <String>[];
      cubit.onSessionRemoved = (workspaceId, sessionId) {
        removed.add(sessionId);
      };
      await composeDraftCache.saveSession(
        workspace.workspaceId,
        session.sessionId,
        const ComposeDraft(text: 'in progress'),
        storage: testHomeStorage,
      );

      await cubit.deleteSession(repo, session.sessionId);
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(composeDraftCache.sessionDraft(session.sessionId), isNull);
      expect(removed, [session.sessionId]);
      expect(
        await ComposeDraftStore(
          fs: testHomeStorage.fs,
          rootPath: testHomeStorage.appDataRoot,
        ).loadSession(workspace.workspaceId, session.sessionId),
        isNull,
      );
    });

    test('deleteWorkspace clears the cached landing compose draft', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_workspace_draft_clear_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/a'),
      ]);
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                _FakeTerminalSession(executable: executable),
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      await cubit.loadWorkspaceData(repo);
      composeDraftCache.setLandingDraft(
        workspace.workspaceId,
        ComposeDraft(text: 'draft'),
      );

      await cubit.deleteWorkspace(repo, workspace.workspaceId);
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(composeDraftCache.landingDraft(workspace.workspaceId), isNull);
    });

    test(
      'connectSession auto-launch does not reconnect queued member shells',
      () async {
        final scheduled = <void Function()>[];
        final fakeSessions = <_FakeTerminalSession>[];
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) {
                final fake = _FakeTerminalSession(executable: executable);
                fakeSessions.add(fake);
                return fake;
              },
          postFrameScheduler: scheduled.add,
          autoLaunchAllMembersOnConnect: () => true,
        );
        addTearDown(cubit.close);
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          // No ACP capability, so members launch PTY shells.
          cli: AgentId('flashskyai'),
          members: [
            TeamMemberConfig(id: 'm-lead', name: 'team-lead'),
            TeamMemberConfig(id: 'm-dev', name: 'developer'),
          ],
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp/auto-launch'),
        ]);
        await cubit.loadWorkspaceData(repo);
        cubit.setActiveWorkspace(workspace.workspaceId);

        await cubit.connectWorkspaceSession(TeamSessionConnect(team));
        await drainPendingAsyncWork();
        await drainPostFrameQueue(scheduled);

        final connectedMembers = fakeSessions
            .expand((session) => session.connectedMembers)
            .toList();
        expect(connectedMembers.where((id) => id == 'm-lead'), hasLength(1));
        expect(connectedMembers.where((id) => id == 'm-dev'), hasLength(1));
        final tab = cubit.tabStore.openTabs.single;
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-lead'),
          isTrue,
        );
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
          isTrue,
        );
      },
    );

    test(
      'mixed openSessionTab seeds member shell with member cli executable',
      () async {
        final fakeSessions = <_FakeTerminalSession>[];
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          cli: AgentId('flashskyai'),
          teamMode: TeamMode.mixed,
          members: [
            TeamMemberConfig(
              id: 'm-lead',
              name: 'team-lead',
              cli: AgentId('claude'),
            ),
          ],
        );
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_mixed_cli_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'flashskyai',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          cliExecutableResolver: (cli) =>
              cli.value == const AgentId('claude').value
              ? 'claude'
              : 'flashskyai',
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) {
                final fake = _FakeTerminalSession(executable: executable);
                fakeSessions.add(fake);
                return fake;
              },
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            team: team,
            member: team.members.first,
            repo: repo,
            connectImmediately: false,
          ),
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(fakeSessions, hasLength(1));
        expect(fakeSessions.single.executable, 'claude');
      },
    );

    test('mixed openSessionTab auto-connects team-lead', () async {
      final fakeSessions = <_FakeTerminalSession>[];
      const team = TeamProfile(
        id: 'team-a',
        name: 'A',
        teamMode: TeamMode.mixed,
        members: [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          TeamMemberConfig(id: 'm-dev', name: 'developer'),
        ],
      );
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_mixed_lead_connect_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,
        memberAcpSeed: memberAcpSeedOf({'claude': false}),

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              final fake = _FakeTerminalSession(executable: executable);
              fakeSessions.add(fake);
              return fake;
            },
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: team,
          member: team.members.first,
          repo: repo,
        ),
      );
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(cubit.tabStore.openTabs.length, 1);
      final tab = cubit.tabStore.openTabs.single;
      await waitUntil(
        () => cubit.isMemberRunning(
          sessionId: tab.info.id,
          memberId: 'team-lead',
        ),
        pump: () async {
          await drainPendingAsyncWork(rounds: 1);
          await postFrame.flush();
        },
      );
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'team-lead'),
        isTrue,
      );
      expect(
        fakeSessions.expand((s) => s.connectedMembers),
        contains('team-lead'),
      );
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
        isFalse,
      );
    });

    test(
      'mixed openSessionTab does not connect non-lead until user connect',
      () async {
        final fakeSessions = <_FakeTerminalSession>[];
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          teamMode: TeamMode.mixed,
          members: [
            TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
            TeamMemberConfig(id: 'm-dev', name: 'developer'),
          ],
        );
        final tmp = await Directory.systemTemp.createTemp('chat_cubit_mixed_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,
          memberAcpSeed: memberAcpSeedOf({'claude': false}),

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) {
                final fake = _FakeTerminalSession(executable: executable);
                fakeSessions.add(fake);
                return fake;
              },
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            team: team,
            member: team.members[1],
            repo: repo,
            connectImmediately: true,
          ),
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.tabStore.openTabs.length, 1);
        final tab = cubit.tabStore.openTabs.single;
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'team-lead'),
          isFalse,
        );
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
          isFalse,
        );
        expect(fakeSessions.expand((s) => s.connectedMembers), isEmpty);

        await cubit.connectWorkspaceSession(
          TeamSessionConnect(team),
          repo: repo,
        );
        await waitUntil(
          () =>
              cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
          pump: () async {
            await drainPendingAsyncWork(rounds: 1);
            await postFrame.flush();
          },
        );
        expect(
          cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'm-dev'),
          isTrue,
        );
        expect(
          fakeSessions.expand((s) => s.connectedMembers),
          contains('m-dev'),
        );
      },
    );

    test(
      'openMemberTab ignores duplicate taps while member connect is pending',
      () async {
        final scheduled = <void Function()>[];
        final fakeSessions = <_FakeTerminalSession>[];
        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [
            TeamMemberConfig(id: 'm-lead', name: 'team-lead'),
            TeamMemberConfig(id: 'm-dev', name: 'developer'),
          ],
        );
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,
          memberAcpSeed: memberAcpSeedOf({'claude': false}),

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        )).session;
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) {
                final fake = _FakeTerminalSession(executable: executable);
                fakeSessions.add(fake);
                return fake;
              },
          postFrameScheduler: scheduled.add,
        );
        addTearDown(cubit.close);

        await cubit.requestOpenSession(
          SessionOpenRequest(
            session: session,
            team: team,
            member: team.members.first,
            repo: repo,
          ),
        );
        await drainPendingAsyncWork();
        // Native teams auto-launch every member: m-dev's shell already
        // connected during the initial open, so the explicit member tap only
        // selects it without queueing a second connect.
        await drainPostFrameQueue(scheduled);
        scheduled.clear();

        // Native teams auto-launch every member on first open, so m-dev's
        // shell is already running: the explicit member tap only selects the
        // member and never queues another connect.
        await cubit.openMemberTab(team, team.members[1]);
        expect(scheduled, isEmpty);

        await cubit.openMemberTab(team, team.members[1]);
        expect(scheduled, isEmpty);

        await drainPostFrameQueue(scheduled);

        expect(
          fakeSessions
              .expand((s) => s.connectedMembers)
              .where((id) => id == 'm-dev'),
          hasLength(1),
        );
      },
    );

    test(
      'openMemberTab reuses existing team workspace when workspace cwd is set',
      () async {
        const team = TeamProfile(
          id: 'team-default',
          name: 'Default Team',
          members: [TeamMemberConfig(id: 'team-lead', name: 'team-lead')],
        );
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_materialize_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        const workspacePath = '/tmp/default-team-workspace';
        final workspace = await repo.createWorkspace([
          const WorkspaceFolder(path: workspacePath),
        ], display: 'Default Team');
        await repo.createSession(
          workspace.workspaceId,
          sessionTeam: team.id,
          rosterMembers: team.members,

          memberClis: {
            for (final m in team.members) m.id: const AgentId('claude'),
          },
        );

        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        await cubit.loadWorkspaceData(repo);
        expect(cubit.state.workspaces, hasLength(1));

        await cubit.openMemberTab(
          team,
          team.members.first,
          repo: repo,
          workspaceCwd: workspacePath,
        );
        await drainPendingAsyncWork();
        await postFrame.flush();

        expect(cubit.state.workspaces, hasLength(1));
        expect(cubit.state.workspaces.single.firstFolderPath, workspacePath);
        expect(cubit.tabStore.openTabs, hasLength(1));
      },
    );
  });

  group('touchSession/toggleSessionPin incremental patch', () {
    test('touchSession patches the session in memory without rescan', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_cubit_touch_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      final created = await repo.createSession(ws.workspaceId);
      final other = await repo.createSession(ws.workspaceId);
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);
      expect(cubit.state.sessions, hasLength(2));

      final otherBefore = cubit.state.sessions.firstWhere(
        (s) => s.sessionId == other.session.sessionId,
      );
      await cubit.touchSession(created.session.sessionId);

      final patched = cubit.state.sessions.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(patched.updatedAt, greaterThan(created.session.updatedAt));
      // 未 touch 的 session 保持同一实例 — 证明没有全量重扫。
      expect(
        cubit.state.sessions.firstWhere(
          (s) => s.sessionId == other.session.sessionId,
        ),
        same(otherBefore),
      );
    });

    test(
      'refreshSessionsForWorkspace picks up a session created after hydration',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_refresh_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(ws.workspaceId);
        expect(cubit.state.sessions, isEmpty);

        final created = await repo.createSession(ws.workspaceId);
        await cubit.refreshSessionsForWorkspace(ws.workspaceId);

        expect(cubit.state.sessions, hasLength(1));
        expect(
          cubit.state.sessions.single.sessionId,
          created.session.sessionId,
        );
      },
    );

    test(
      'refreshWorkspaceFromHome adds a new workspace without dropping sessions',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_workspace_refresh_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final first = await repo.createWorkspace([WorkspaceFolder(path: '/a')]);
        final firstSession = await repo.createSession(first.workspaceId);
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(first.workspaceId);
        expect(cubit.state.sessions, hasLength(1));

        final second = await repo.createWorkspace([
          WorkspaceFolder(path: '/b'),
        ]);
        final secondSession = await repo.createSession(second.workspaceId);
        await cubit.refreshWorkspaceFromHome(second.workspaceId);

        expect(
          cubit.state.workspaces.map((w) => w.workspaceId),
          containsAll([first.workspaceId, second.workspaceId]),
        );
        final ids = cubit.state.sessions.map((s) => s.sessionId).toSet();
        expect(ids, contains(firstSession.session.sessionId));
        expect(ids, contains(secondSession.session.sessionId));
      },
    );

    test('createSession notifies the local session-created hook', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_create_hook_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      await cubit.loadWorkspaceIndex(repo);
      final createdRows = <AppSession>[];
      cubit.onSessionCreated = createdRows.add;

      final created = await cubit.createSession(ws.workspaceId, repo);

      expect(created.workspaceId, ws.workspaceId);
      expect(createdRows.single.sessionId, created.sessionId);
    });

    test(
      'applyRemoteSessionList upserts and removes rows without echoing',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_remote_list_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);
        var createdRows = 0;
        cubit.onSessionCreated = (_) => createdRows++;

        cubit.applyRemoteSessionList(
          workspaceId: 'ws-1',
          upserted: const [
            {'sessionId': 'remote-1', 'display': 'Remote', 'createdAt': 1},
          ],
        );
        expect(cubit.state.sessions.single.sessionId, 'remote-1');
        expect(cubit.state.sessions.single.display, 'Remote');

        cubit.applyRemoteSessionList(
          workspaceId: 'ws-1',
          removed: const ['remote-1'],
        );
        expect(cubit.state.sessions, isEmpty);
        expect(createdRows, 0);
      },
    );

    test('upsertRemoteSessionHint appends a placeholder once', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_remote_hint_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      cubit.upsertRemoteSessionHint(sessionId: 'remote-1', workspaceId: 'ws-1');
      cubit.upsertRemoteSessionHint(sessionId: 'remote-1', workspaceId: 'ws-1');

      expect(cubit.state.sessions, hasLength(1));
      final hint = cubit.state.sessions.single;
      expect(hint.sessionId, 'remote-1');
      expect(hint.workspaceId, 'ws-1');
      expect(hint.display, 'remote-1');
    });

    test('toggleSessionPin patches pinned and updatedAt in memory', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_toggle_pin_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      final created = await repo.createSession(ws.workspaceId);
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);

      await cubit.toggleSessionPin(created.session.sessionId);

      final patched = cubit.state.sessions.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(patched.pinned, isTrue);
      expect(patched.updatedAt, greaterThan(created.session.updatedAt));
    });

    test(
      'compose inject bumps session updatedAt without keyboard capture',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'chat_cubit_inject_touch_',
        );
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        final created = await repo.createSession(ws.workspaceId);
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(ws.workspaceId);

        await cubit.sessionRuntime.deliverUserCommandToMember(
          created.session.sessionId,
          'member-1',
          'hello from compose',
          directToPty: true,
        );
        await drainPendingAsyncWork();

        final patched = cubit.state.sessions.singleWhere(
          (s) => s.sessionId == created.session.sessionId,
        );
        expect(patched.updatedAt, greaterThan(created.session.updatedAt));
      },
    );
  });

  group('archiveSession / unarchiveSession', () {
    test('archiveSession sets archived without removing session', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_cubit_archive_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      final created = await repo.createSession(ws.workspaceId);
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);

      await cubit.archiveSession(created.session.sessionId);

      final patched = cubit.state.sessions.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(patched.archived, isTrue);
      expect(cubit.state.sessions, hasLength(1));
    });

    test('unarchiveSession clears archived', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_cubit_unarchive_',
      );
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      final created = await repo.createSession(ws.workspaceId);
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);
      await cubit.archiveSession(created.session.sessionId);
      await cubit.unarchiveSession(created.session.sessionId);

      final patched = cubit.state.sessions.singleWhere(
        (s) => s.sessionId == created.session.sessionId,
      );
      expect(patched.archived, isFalse);
    });
  });

  group('ChatCubit list hydrate vs document hydrate', () {
    test(
      'ensureSessionsForWorkspace loads list rows without marking them as documents',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_list_hydrate_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        final created = (await repo.createSession(ws.workspaceId)).session;
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(ws.workspaceId);
        final row = cubit.state.sessions.singleWhere(
          (s) => s.sessionId == created.sessionId,
        );
        expect(row.display, created.display);
        expect(cubit.sessionHasDocument(created.sessionId), isFalse);

        final full = await cubit.hydrateSessionDocument(
          ws.workspaceId,
          created.sessionId,
        );
        expect(full!.folders, isNotEmpty);
        expect(cubit.sessionHasDocument(created.sessionId), isTrue);
        expect(
          cubit.state.sessions
              .singleWhere((s) => s.sessionId == created.sessionId)
              .folders,
          isNotEmpty,
        );

        await cubit.ensureSessionsForWorkspace(ws.workspaceId); // 第二次应 no-op
        expect(
          cubit.state.sessions
              .singleWhere((s) => s.sessionId == created.sessionId)
              .folders,
          isNotEmpty,
        );
      },
    );

    test(
      'mergeWorkspaceSessions overlays list fields without replacing documents',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_list_merge_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        final created = (await repo.createSession(ws.workspaceId)).session;
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(ws.workspaceId);
        await cubit.hydrateSessionDocument(ws.workspaceId, created.sessionId);

        final document = cubit.state.sessions.singleWhere(
          (s) => s.sessionId == created.sessionId,
        );
        final row = AppSession(
          sessionId: document.sessionId,
          workspaceId: document.workspaceId,
          display: 'renamed-from-index',
          sessionTeam: document.sessionTeam,
          createdAt: document.createdAt,
          updatedAt: document.updatedAt + 1,
          archived: document.archived,
          pinned: true,
          sortOrder: document.sortOrder,
          purpose: document.purpose,
          workflowId: document.workflowId,
        );
        final snap = cubit.dataStore.mergeWorkspaceSessions(
          current: cubit.stateSnapshot(),
          workspaceId: ws.workspaceId,
          workspaceSessions: [row],
        );
        final merged = snap.sessions.singleWhere(
          (s) => s.sessionId == created.sessionId,
        );
        expect(merged.folders, isNotEmpty);
        expect(merged.members, document.members);
        expect(merged.display, 'renamed-from-index');
        expect(merged.pinned, isTrue);
        expect(merged.updatedAt, document.updatedAt + 1);
        expect(cubit.sessionHasDocument(created.sessionId), isTrue);
      },
    );

    test('loadWorkspaceIndex clears document tracking', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_index_clear_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      await cubit.loadWorkspaceIndex(repo);
      final created = await cubit.createSession(ws.workspaceId, repo);
      expect(cubit.sessionHasDocument(created.sessionId), isTrue);

      await cubit.loadWorkspaceIndex(repo);
      expect(cubit.state.sessions, isEmpty);
      expect(cubit.sessionHasDocument(created.sessionId), isFalse);
    });

    test('createSession marks the new id as a document', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_create_doc_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      await cubit.loadWorkspaceIndex(repo);
      final created = await cubit.createSession(ws.workspaceId, repo);
      expect(cubit.sessionHasDocument(created.sessionId), isTrue);
      expect(created.folders, isNotEmpty);
    });

    test('requestOpenSession hydrates list row before launch', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_open_hydrate_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
      final created = (await repo.createSession(ws.workspaceId)).session;
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);
      final row = cubit.state.sessions.singleWhere(
        (s) => s.sessionId == created.sessionId,
      );
      expect(row.folders, isNotEmpty);
      expect(row.members, isEmpty);
      expect(cubit.sessionHasDocument(created.sessionId), isFalse);

      final status = await cubit.requestOpenSession(
        SessionOpenRequest(
          session: row,
          workspace: cubit.state.workspaces.single,
          connectImmediately: false,
          repo: repo,
        ),
      );
      expect(status, isNot(SessionOpenStatus.blockedMixedMemberTargets));
      expect(cubit.sessionHasDocument(created.sessionId), isTrue);
      expect(
        cubit.state.sessions
            .singleWhere((s) => s.sessionId == created.sessionId)
            .folders,
        isNotEmpty,
      );
    });

    test(
      'loadWorkspaceData marks every loaded session as a document',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_load_docs_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        final created = (await repo.createSession(ws.workspaceId)).session;
        await cubit.loadWorkspaceData(repo);
        expect(cubit.sessionHasDocument(created.sessionId), isTrue);
        expect(
          cubit.state.sessions
              .singleWhere((s) => s.sessionId == created.sessionId)
              .folders,
          isNotEmpty,
        );
      },
    );

    test(
      'hydrateSessionDocument reloads from disk when marked but missing from state',
      () async {
        final tmp = await Directory.systemTemp.createTemp('chat_hydrate_gap_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: testHomeStorage,
        );
        final postFrame = PostFrameTestHarness();
        final cubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: testHomeStorage,
          sessionRepository: repo,
          postFrameScheduler: postFrame.scheduler,
        );
        _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

        final ws = await repo.createWorkspace([WorkspaceFolder(path: '/p')]);
        final created = (await repo.createSession(ws.workspaceId)).session;
        await cubit.loadWorkspaceIndex(repo);
        await cubit.ensureSessionsForWorkspace(ws.workspaceId);
        await cubit.hydrateSessionDocument(ws.workspaceId, created.sessionId);
        expect(cubit.sessionHasDocument(created.sessionId), isTrue);

        cubit.ingestWorkspaceSessionSnapshot(
          workspaces: cubit.state.workspaces,
          sessions: const [],
        );
        expect(cubit.state.sessions, isEmpty);
        expect(cubit.sessionHasDocument(created.sessionId), isTrue);

        final reloaded = await cubit.hydrateSessionDocument(
          ws.workspaceId,
          created.sessionId,
        );
        expect(reloaded, isNotNull);
        expect(reloaded!.folders, isNotEmpty);
        expect(
          cubit.state.sessions
              .singleWhere((s) => s.sessionId == created.sessionId)
              .folders,
          isNotEmpty,
        );
      },
    );

    test('concurrent hydrateSessionDocument reads the document once', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'chat_doc_single_flight_',
      );
      final repo = _CountingSessionRepository(
        rootDir: tmp.path,
        storage: testHomeStorage,
        registry: AgentCatalog.instance,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/p'),
      ]);
      final created = (await repo.createSession(ws.workspaceId)).session;
      await cubit.loadWorkspaceIndex(repo);
      await cubit.ensureSessionsForWorkspace(ws.workspaceId);
      expect(cubit.sessionHasDocument(created.sessionId), isFalse);

      final first = cubit.hydrateSessionDocument(
        ws.workspaceId,
        created.sessionId,
      );
      final second = cubit.hydrateSessionDocument(
        ws.workspaceId,
        created.sessionId,
      );
      repo.gate.complete();
      final results = await Future.wait([first, second]);

      expect(repo.loadSessionCalls, 1);
      expect(results[0], isNotNull);
      expect(identical(results[0], results[1]), isTrue);
      expect(cubit.sessionHasDocument(created.sessionId), isTrue);
    });

    test('failed hydrateSessionDocument propagates, has no unhandled error, '
        'and retries', () async {
      final tmp = await Directory.systemTemp.createTemp('chat_doc_fail_');
      final repo = _ThrowingSessionRepository(
        rootDir: tmp.path,
        storage: testHomeStorage,
        registry: AgentCatalog.instance,
      );
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
      );
      _registerTempCubitCleanup(tmp: tmp, cubit: cubit, postFrame: postFrame);

      var thrown = 0;
      Object? unhandled;
      await runZonedGuarded(
        () async {
          for (var attempt = 0; attempt < 2; attempt++) {
            try {
              await cubit.hydrateSessionDocument('ws-1', 'session-1');
            } on FileSystemException {
              thrown++;
            }
          }
          await Future<void>.delayed(Duration.zero);
        },
        (error, stack) {
          unhandled = error;
        },
      );

      expect(thrown, 2);
      expect(repo.loadSessionCalls, 2);
      expect(unhandled, isNull);
    });
  });
}

class _ThrowingSessionRepository extends SessionRepository {
  _ThrowingSessionRepository({
    required super.rootDir,
    required super.storage,
    required super.registry,
  });

  int loadSessionCalls = 0;

  @override
  Future<AppSession?> loadSession(String workspaceId, String sessionId) async {
    loadSessionCalls++;
    throw const FileSystemException('storage transport unavailable');
  }
}

class _CountingSessionRepository extends SessionRepository {
  _CountingSessionRepository({
    required super.rootDir,
    required super.storage,
    required super.registry,
  });

  int loadSessionCalls = 0;
  final Completer<void> gate = Completer<void>();

  @override
  Future<AppSession?> loadSession(String workspaceId, String sessionId) async {
    loadSessionCalls++;
    await gate.future;
    return super.loadSession(workspaceId, sessionId);
  }
}
