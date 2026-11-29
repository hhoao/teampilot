import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/chat/session/session_connect_request.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/expert_hub/builtin_member_templates.dart';
import 'package:teampilot/services/expert_hub/expert_hub_catalog.dart';
import 'package:teampilot/services/expert_hub/expert_member_materializer.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/storage/launch_profile_provisioner.dart';

import '../support/fake_terminal_session.dart';
import '../support/fixed_resume_lifecycle_service.dart';
import '../support/post_frame_test_harness.dart';
import '../support/test_runtime_context.dart';
import '../support/member_acp_seed.dart';

String _testExecutable() => 'flashskyai';

/// Materializes a roster from the built-in expert catalog (test-local snapshot).
TeamProfile _withBuiltinMembers(TeamProfile team) =>
    ExpertMemberMaterializer.materializeTeam(
      team,
      MemberCatalogSnapshot({for (final m in builtinExpertMembers()) m.key: m}),
    );

Future<void> _deleteTempDirBestEffort(Directory dir) =>
    deleteTempDirBestEffort(dir);

Future<void> _tearDownChatCubitWithSessionPersist(
  ChatCubit cubit,
  PostFrameTestHarness postFrame,
) => tearDownChatCubitWithSessionPersist(cubit, postFrame);

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());
  setUp(() {
    setUpTestAppStorage();
    AgentCatalog.instance.configure(storage: testHomeStorage);
  });

  tearDown(() {
    tearDownTestAppStorage();
  });

  test('launch notification keeps first typed warning and explicit agent', () {
    final cubit = testChatCubit(executableResolver: _testExecutable);
    addTearDown(cubit.close);
    const first = SessionHomeWarning.credentialsMissing(
      diagnosticCode: 'opencode_credentials_missing',
    );
    const second = SessionHomeWarning.generic('later_diagnostic');

    cubit.emitLaunchWarnings(const [
      first,
      second,
    ], agentId: const AgentId('opencode'));

    final notification = cubit.state.snackbarMessage;
    expect(notification?.warning, same(first));
    expect(notification?.agentId, const AgentId('opencode'));
    expect(notification?.message, 'opencode_credentials_missing');
  });

  test('opening a team session tab starts team-lead member shell', () async {
    final team = _withBuiltinMembers(
      TeamProfile(
        id: LaunchProfileProvisioner.defaultNativeTeamId,
        name: 'Default Native Team',
        roster: TeamMemberNaming.defaultRoster(),
      ),
    );
    final postFrame = PostFrameTestHarness();
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: (await Directory.systemTemp.createTemp('sidebar_sess_')).path,
      storage: testHomeStorage,
    );
    final workspace = await repo.createWorkspace([
      WorkspaceFolder(path: '/work/current'),
    ]);
    final session = (await repo.createSession(
      workspace.workspaceId,
      sessionTeam: team.id,
      rosterMembers: team.members,
      memberAcpSeed: memberAcpSeedOf({'claude': false}),

      memberClis: {for (final m in team.members) m.id: const AgentId('claude')},
    )).session;
    final chatCubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: _testExecutable,
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
      sessionRepository: repo,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) =>
              FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
                scrollbackLines: scrollbackLines,
              ),
      postFrameScheduler: postFrame.scheduler,
      lifecycleService: FixedResumeLifecycleService(resume: false),
    );
    addTearDown(chatCubit.close);
    await chatCubit.loadWorkspaceData(repo);

    await chatCubit.requestOpenSession(
      SessionOpenRequest(
        session: session,
        team: team,
        member: team.members.first,
        repo: repo,
      ),
    );
    await drainPendingAsyncWork();
    await postFrame.flush();

    expect(chatCubit.activeTab?.info.id, session.sessionId);
    expect(chatCubit.activeTab?.selectedMemberId, 'team-lead');
    expect(
      chatCubit.isMemberRunning(
        sessionId: session.sessionId,
        memberId: 'team-lead',
      ),
      isTrue,
    );
  });

  test('chat cubit manages tabs and selection', () async {
    final postFrame = PostFrameTestHarness();
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: _testExecutable,
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) =>
              FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
                scrollbackLines: scrollbackLines,
              ),
      postFrameScheduler: postFrame.scheduler,
    );
    expect(cubit.tabStore.openTabs, isEmpty);
    expect(cubit.activeTab, isNull);

    final team = TeamProfile(
      id: 'test-team',
      name: 'Test',
      members: const [
        TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
        TeamMemberConfig(id: 'dev', name: 'developer'),
      ],
    );

    await cubit.openMemberTab(team, team.members[0]);
    await postFrame.flush();

    cubit.syncTeam(team);
    expect(cubit.activeTab?.selectedMemberId, 'team-lead');

    cubit.selectMember('dev');
    expect(cubit.activeTab?.selectedMemberId, 'dev');
  });

  test('chat cubit opens member shells inside one session tab', () async {
    final postFrame = PostFrameTestHarness();
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: _testExecutable,
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) =>
              FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
                scrollbackLines: scrollbackLines,
              ),
      postFrameScheduler: postFrame.scheduler,
    );
    final team = TeamProfile(
      id: 'test-team',
      name: 'Test',
      members: const [
        TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
        TeamMemberConfig(id: 'dev', name: 'developer'),
      ],
    );

    await cubit.openMemberTab(team, team.members[0]);
    await cubit.openMemberTab(team, team.members[1]);
    await postFrame.flush();

    expect(cubit.tabStore.openTabs.length, 1);
    final tab = cubit.tabStore.openTabs.single;
    expect(tab.info.id, 'local-test-team');
    expect(tab.selectedMemberId, 'dev');
    expect(
      cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'team-lead'),
      isTrue,
    );
    expect(
      cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'dev'),
      isTrue,
    );
  });

  test(
    'chat cubit launches Claude members with team dir and settings file',
    () async {
      final tmp = await Directory.systemTemp.createTemp('chat_claude_cfg_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final sessions = <FakeTerminalSession>[];
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'claude',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              final session = FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
              );
              sessions.add(session);
              return session;
            },
        postFrameScheduler: postFrame.scheduler,
        lifecycleService: SessionLifecycleService(
          cliToolRegistry: AgentCatalog.instance,
          storage: testHomeStorage,
          storageRootsResolver: () async => testRuntimeContext(tmp.path),
        ),
      );
      const team = TeamProfile(
        id: 'test-team',
        name: 'Test',
        cli: AgentId('claude'),
        members: [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead', model: 'opus'),
          TeamMemberConfig(id: 'dev', name: 'developer', model: 'sonnet'),
        ],
      );

      await cubit.openMemberTab(team, team.members[1]);
      await postFrame.flush();

      expect(sessions, hasLength(1));
      final claudeDir =
          sessions.single.lastExtraEnvironments.single?['CLAUDE_CONFIG_DIR'];
      expect(claudeDir, isNotNull);
      expect(claudeDir, contains(p.join('workspace', 'workspaces')));
      expect(claudeDir, endsWith(p.join('runtime', 'claude')));
      expect(
        sessions.single.lastExtraEnvironments.single?[ClaudeProviderCapability
            .settingsFileEnvKey],
        p.join(claudeDir!, 'settings', 'dev.json'),
      );
    },
  );

  test(
    'chat cubit connectSession starts all members when auto-launch enabled',
    () async {
      final tmp = await Directory.systemTemp.createTemp('connect_all_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final team = TeamProfile(
        id: 'test-team',
        name: 'Test',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          TeamMemberConfig(id: 'dev', name: 'developer'),
        ],
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/wd'),
      ]);
      await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,
        memberAcpSeed: memberAcpSeedOf({'claude': false}),

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      );
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _testExecutable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                FakeTerminalSession(
                  fs: testHomeStorage.fs,
                  executable: executable,
                  scrollbackLines: scrollbackLines,
                ),
        postFrameScheduler: postFrame.scheduler,
        autoLaunchAllMembersOnConnect: () => true,
      );
      addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);

      cubit.syncTeam(team);
      await cubit.connectWorkspaceSession(TeamSessionConnect(team), repo: repo);
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(cubit.tabStore.openTabs.length, 1);
      final tab = cubit.tabStore.openTabs.single;
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'team-lead'),
        isTrue,
      );
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'dev'),
        isTrue,
      );
      expect(tab.selectedMemberId, 'team-lead');
    },
  );

  test(
    'chat cubit connectSession native team starts all members with pref off',
    () async {
      final tmp = await Directory.systemTemp.createTemp('connect_one_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final postFrame = PostFrameTestHarness();
      final team = TeamProfile(
        id: 'test-team',
        name: 'Test',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          TeamMemberConfig(id: 'dev', name: 'developer'),
        ],
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/wd'),
      ]);
      await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,
        memberAcpSeed: memberAcpSeedOf({'claude': false}),

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      );
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _testExecutable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                FakeTerminalSession(
                  fs: testHomeStorage.fs,
                  executable: executable,
                  scrollbackLines: scrollbackLines,
                ),
        postFrameScheduler: postFrame.scheduler,
        autoLaunchAllMembersOnConnect: () => false,
      );
      addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);

      cubit.syncTeam(team);
      await cubit.connectWorkspaceSession(TeamSessionConnect(team), repo: repo);
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(cubit.tabStore.openTabs.length, 1);
      final tab = cubit.tabStore.openTabs.single;
      // Native teams launch every member shell regardless of the
      // auto-launch preference.
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'team-lead'),
        isTrue,
      );
      expect(
        cubit.isMemberRunning(sessionId: tab.info.id, memberId: 'dev'),
        isTrue,
      );
      expect(tab.selectedMemberId, 'team-lead');
    },
  );

  test(
    'chat cubit keeps persisted session tabs separate from member selection',
    () async {
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _testExecutable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                FakeTerminalSession(
                  fs: testHomeStorage.fs,
                  executable: executable,
                  scrollbackLines: scrollbackLines,
                ),
        postFrameScheduler: postFrame.scheduler,
      );
      final team = TeamProfile(
        id: 'test-team',
        name: 'Test',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
          TeamMemberConfig(id: 'dev', name: 'developer'),
        ],
      );
      final session = AppSession(
        sessionId: 'session-1',
        workspaceId: 'proj-test-2',
        folders: const [WorkspaceFolder(path: '/tmp')],
        display: 'Session One',
        sessionTeam: 'test-team',
        cliTeamName: 'test-team-1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'team-lead',
            taskId: 'task-lead',
          ),
          SessionMemberBinding(rosterMemberId: 'dev', taskId: 'task-dev'),
        ],
        createdAt: 1,
        updatedAt: 1,
      );

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: team,
          member: team.members.first,
        ),
      );
      await drainPendingAsyncWork();
      await cubit.openMemberTab(team, team.members[0]);
      await cubit.openMemberTab(team, team.members[1]);
      await drainPendingAsyncWork();
      await postFrame.flush();

      expect(cubit.tabStore.openTabs.length, 1);
      expect(cubit.tabStore.openTabs.single.info.id, 'session-1');
      expect(cubit.activeTab?.info.id, 'session-1');
      expect(cubit.activeTab?.selectedMemberId, 'dev');
      expect(
        cubit.isMemberRunning(sessionId: 'session-1', memberId: 'team-lead'),
        isTrue,
      );
      expect(
        cubit.isMemberRunning(sessionId: 'session-1', memberId: 'dev'),
        isTrue,
      );
    },
  );

  test('openSessionTab first launch uses session-id not resume', () async {
    final tmp = await Directory.systemTemp.createTemp('open_sess_');
    addTearDown(() => _deleteTempDirBestEffort(tmp));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: testHomeStorage,
    );
    final team = TeamProfile(
      id: 'tid',
      name: 'TName',
      members: const [TeamMemberConfig(id: 'lid', name: 'team-lead')],
    );
    final workspace = await repo.createWorkspace([
      WorkspaceFolder(path: '/wd'),
    ]);
    await repo.createSession(
      workspace.workspaceId,
      sessionTeam: team.id,
      rosterMembers: team.members,
      memberAcpSeed: memberAcpSeedOf({'claude': false}),

      memberClis: {for (final m in team.members) m.id: const AgentId('claude')},
    );
    FakeTerminalSession? captured;
    final postFrame = PostFrameTestHarness();
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: _testExecutable,
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) {
            captured = FakeTerminalSession(
              fs: testHomeStorage.fs,
              executable: executable,
            );
            return captured!;
          },
      postFrameScheduler: postFrame.scheduler,
    );
    addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
    await cubit.loadWorkspaceData(repo);
    final rel = cubit.state.sessions.single;
    await cubit.requestOpenSession(
      SessionOpenRequest(
        session: rel,
        team: team,
        member: team.members.first,
        repo: repo,
      ),
    );
    await drainPendingAsyncWork();
    await postFrame.flush();
    await drainPendingAsyncWork();
    expect(captured, isNotNull);
    expect(captured!.lastResumeSessionIds.last, isNull);
    expect(captured!.lastFixedSessionIds.last, rel.members.single.taskId);
  });

  test('openSessionTab started session uses resume not session-id', () async {
    final tmp = await Directory.systemTemp.createTemp('open_sess_');
    addTearDown(() => _deleteTempDirBestEffort(tmp));
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: testHomeStorage,
    );
    final team = TeamProfile(
      id: 'tid',
      name: 'TName',
      members: const [TeamMemberConfig(id: 'lid', name: 'team-lead')],
    );
    final workspace = await repo.createWorkspace([
      WorkspaceFolder(path: '/wd'),
    ]);
    final session = (await repo.createSession(
      workspace.workspaceId,
      sessionTeam: team.id,
      rosterMembers: team.members,
      memberAcpSeed: memberAcpSeedOf({'claude': false}),

      memberClis: {for (final m in team.members) m.id: const AgentId('claude')},
    )).session;
    await repo.markSessionLaunched(session.sessionId);

    FakeTerminalSession? captured;
    final postFrame = PostFrameTestHarness();
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: _testExecutable,
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) {
            captured = FakeTerminalSession(
              fs: testHomeStorage.fs,
              executable: executable,
            );
            return captured!;
          },
      postFrameScheduler: postFrame.scheduler,
      lifecycleService: FixedResumeLifecycleService(resume: true),
    );
    addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
    await cubit.loadWorkspaceData(repo);
    final rel = cubit.state.sessions.single;
    await cubit.requestOpenSession(
      SessionOpenRequest(
        session: rel,
        team: team,
        member: team.members.first,
        repo: repo,
      ),
    );
    await drainPendingAsyncWork();
    await postFrame.flush();
    expect(captured!.lastResumeSessionIds.last, rel.members.single.taskId);
    expect(captured!.lastFixedSessionIds.last, isNull);
  });

  test(
    'openSessionTab started session without CLI descriptor uses session-id',
    () async {
      final tmp = await Directory.systemTemp.createTemp('open_sess_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final team = TeamProfile(
        id: 'tid',
        name: 'TName',
        members: const [TeamMemberConfig(id: 'lid', name: 'team-lead')],
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/wd'),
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
      await repo.markSessionLaunched(session.sessionId);

      FakeTerminalSession? captured;
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _testExecutable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              captured = FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
              );
              return captured!;
            },
        postFrameScheduler: postFrame.scheduler,
        lifecycleService: FixedResumeLifecycleService(resume: false),
      );
      addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);
      final rel = cubit.state.sessions.single;
      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: rel,
          team: team,
          member: team.members.first,
          repo: repo,
        ),
      );
      await drainPendingAsyncWork();
      await postFrame.flush();
      expect(captured!.lastResumeSessionIds.last, isNull);
      expect(captured!.lastFixedSessionIds.last, rel.members.single.taskId);
    },
  );

  test(
    'openSessionTab passes session additionalDirectories to connect',
    () async {
      final tmp = await Directory.systemTemp.createTemp('open_sess_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final team = TeamProfile(
        id: 'tid',
        name: 'TName',
        members: const [TeamMemberConfig(id: 'lid', name: 'team-lead')],
      );
      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/root'),
        WorkspaceFolder(path: '/extra'),
      ]);
      await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,
        memberAcpSeed: memberAcpSeedOf({'claude': false}),

        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      );
      FakeTerminalSession? captured;
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: _testExecutable,
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              captured = FakeTerminalSession(
                fs: testHomeStorage.fs,
                executable: executable,
              );
              return captured!;
            },
        postFrameScheduler: postFrame.scheduler,
      );
      addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);
      final rel = cubit.state.sessions.single;
      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: rel,
          team: team,
          member: team.members.first,
          repo: repo,
        ),
      );
      await drainPendingAsyncWork();
      await postFrame.flush();
      expect(captured!.lastAdditionalDirectoriesLists.last, ['/extra']);
    },
  );

  test(
    'ensureSession uses binding.cli over live profile and replaces stale shell',
    () async {
      final tmp = await Directory.systemTemp.createTemp('ensure_cli_lock_');
      addTearDown(() => _deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final liveTeam = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('cursor'),
        teamMode: TeamMode.mixed,
        members: [
          TeamMemberConfig(
            id: 'team-lead',
            name: 'Lead',
            cli: AgentId('cursor'),
          ),
        ],
      );
      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/w'),
      ]);
      final session = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: liveTeam.id,
        rosterMembers: liveTeam.members,
        memberClis: {'team-lead': const AgentId('claude')},
      )).session;
      expect(session.bindingFor('team-lead')?.cli, const AgentId('claude'));

      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'fallback',
        cliExecutableResolver: (cli) => 'bin-${cli.value}',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                FakeTerminalSession(
                  fs: testHomeStorage.fs,
                  executable: executable,
                  scrollbackLines: scrollbackLines,
                ),
        postFrameScheduler: postFrame.scheduler,
        lifecycleService: FixedResumeLifecycleService(resume: false),
      );
      addTearDown(() => _tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          team: liveTeam,
          member: liveTeam.members.first,
          repo: repo,
        ),
      );
      await drainPendingAsyncWork();
      await postFrame.flush();

      final tab = cubit.tabStore.activeTabs.single;
      expect(tab.selectedMemberId, 'team-lead');
      // Simulate a stale idle shell created under the live Cursor profile.
      tab.shells['team-lead']?.disconnect();
      final stale = FakeTerminalSession(
        fs: testHomeStorage.fs,
        executable: 'bin-cursor',
      );
      tab.attachShell('team-lead', stale);

      final ensured = cubit.ensureSession(liveTeam);
      expect(ensured, isNotNull);
      expect(ensured, isNot(same(stale)));
      expect(ensured!.executable, 'bin-claude');
      expect(tab.shells['team-lead']?.executable, 'bin-claude');
    },
  );
}
