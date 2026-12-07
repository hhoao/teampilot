import 'dart:async';
import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/cubits/chat_state.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/session_create_request.dart';
import 'package:teampilot/services/chat/session/session_workbench_view.dart';
import 'package:teampilot/services/chat/session/session_open_status.dart';
import 'package:teampilot/services/chat/session/session_data_store.dart';
import 'package:teampilot/services/chat/launch/session_launch_service.dart';
import 'package:teampilot/services/chat/runtime/tab_session_runtime_coordinator.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/session_continue_overrides.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_scheduler.dart';
import 'package:teampilot/services/chat/launch/launch_factory.dart';
import 'package:teampilot/services/chat/launch/session/session_launch_coordinator.dart';
import 'package:teampilot/services/chat/launch/session/session_launch_workspace_index.dart';
import 'package:teampilot/services/chat/launch/session/session_tab_surface_coordinator.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/chat/launch/session/launch_acp_policy.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

void main() {
  group('stable member taskId staging', () {
    test('provisional team bindings use plan taskIds not sessionId', () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('ws-1');
      final workspace = Workspace(
        workspaceId: 'ws-1',
        folders: const [WorkspaceFolder(path: '/proj')],
        createdAt: 1,
        updatedAt: 1,
      );
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'Lead'),
          TeamMemberConfig(id: 'builder', name: 'Builder'),
        ],
        cli: AgentId('claude'),
      );

      final host = _CapturingHost(
        ChatState(workspaces: [workspace]),
        tabStore: tabStore,
      );
      final coordinator = _coordinatorForStaging(
        host: host,
        tabStore: tabStore,
      );

      const fixedSessionId = 'sess-fixed-aaaaaaaaaaaaaaaa';
      final status = await coordinator.createAndOpen(
        SessionCreateRequest(
          workspace: workspace,
          isPersonal: false,
          team: team,
          member: team.members.first,
          fixedSessionId: fixedSessionId,
        ),
      );

      expect(status, SessionOpenStatus.opened);
      expect(host.appended, hasLength(1));

      final provisional = host.appended.single;
      expect(provisional.sessionId, fixedSessionId);
      expect(provisional.members, isNotEmpty);
      for (final binding in provisional.members) {
        expect(
          binding.taskId,
          isNot(equals(fixedSessionId)),
          reason: 'placeholder taskId=sessionId must not be used',
        );
        expect(binding.taskId, isNotEmpty);
      }
      expect(
        provisional.members.map((m) => m.taskId).toSet().length,
        provisional.members.length,
      );
      expect(
        provisional.members.any((m) => m.rosterMemberId == 'team-lead'),
        isTrue,
      );
      expect(provisional.memberTargets, isNotEmpty);
    });

    test('team provisional bindings keep taskIds through persist', () async {
      final tmp = await Directory.systemTemp.createTemp(
        'pipeline_stable_task_id_',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));

      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/proj'),
      ]);
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'Lead'),
          TeamMemberConfig(id: 'builder', name: 'Builder'),
        ],
        cli: AgentId('claude'),
      );

      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId(workspace.workspaceId);
      final host = _CapturingHost(
        ChatState(workspaces: [workspace]),
        tabStore: tabStore,
        lifecycle: SessionLifecycleService(
          cliToolRegistry: AgentCatalog.instance,
          storage: fakeHomeStorage(),
          loadPresets: () => const [],
        ),
        sessionRepository: repo,
      );
      final service = buildSessionLaunchService(
        host: host,
        storage: fakeHomeStorage(),
      );

      const fixedSessionId = 'sess-persist-bbbbbbbbbbbbbbbb';
      final status = await service.requestCreateAndOpenSession(
        SessionCreateRequest(
          workspace: workspace,
          isPersonal: false,
          team: team,
          member: team.members.first,
          repo: repo,
          fixedSessionId: fixedSessionId,
        ),
      );
      expect(status, SessionOpenStatus.opened);
      expect(host.appended, hasLength(1));
      final provisional = host.appended.single;

      await _waitUntil(() => host.replaced.isNotEmpty);

      final persisted = host.replaced.single;
      expect(persisted.sessionId, fixedSessionId);
      expect(provisional.members, isNotEmpty);
      for (final p in provisional.members) {
        expect(p.taskId, isNot(equals(fixedSessionId)));
        final after = persisted.bindingFor(p.rosterMemberId);
        expect(after, isNotNull);
        expect(
          after!.taskId,
          p.taskId,
          reason: 'taskId must survive persist for ${p.rosterMemberId}',
        );
      }
    });

    test(
      'persistSessionIfNeeded forwards staged members to createSession',
      () async {
        final workspace = Workspace(
          workspaceId: 'ws-1',
          folders: const [WorkspaceFolder(path: '/proj')],
          createdAt: 1,
          updatedAt: 1,
        );
        final team = TeamProfile(
          id: 'team-1',
          name: 'Team',
          members: const [
            TeamMemberConfig(id: 'team-lead', name: 'Lead'),
            TeamMemberConfig(id: 'builder', name: 'Builder'),
          ],
          cli: AgentId('claude'),
        );
        final capturer = _CapturingSessionRepository();
        final tabStore = ChatTabStore(storage: fakeHomeStorage())
          ..setActiveWorkspaceId('ws-1');
        final host = _CapturingHost(
          ChatState(workspaces: [workspace]),
          tabStore: tabStore,
          lifecycle: SessionLifecycleService(
            cliToolRegistry: AgentCatalog.instance,
            storage: fakeHomeStorage(),
            loadPresets: () => const [],
          ),
          sessionRepository: capturer,
        );
        final service = buildSessionLaunchService(
          host: host,
          storage: fakeHomeStorage(),
        );

        const fixedSessionId = 'sess-forward-cccccccccccccccc';
        final status = await service.requestCreateAndOpenSession(
          SessionCreateRequest(
            workspace: workspace,
            isPersonal: false,
            team: team,
            member: team.members.first,
            repo: capturer,
            fixedSessionId: fixedSessionId,
          ),
        );
        expect(status, SessionOpenStatus.opened);
        expect(host.appended, hasLength(1));
        final provisional = host.appended.single;

        await _waitUntil(() => capturer.createCalls.isNotEmpty);

        final call = capturer.createCalls.single;
        expect(call.fixedSessionId, fixedSessionId);
        expect(call.members, isNotNull);
        expect(
          call.members!.map((m) => m.rosterMemberId).toSet(),
          provisional.members.map((m) => m.rosterMemberId).toSet(),
        );
        for (final p in provisional.members) {
          final forwarded = call.members!.firstWhere(
            (m) => m.rosterMemberId == p.rosterMemberId,
          );
          expect(forwarded.taskId, p.taskId);
        }
        expect(call.memberTargets, provisional.memberTargets);
      },
    );

    test('persistSessionIfNeeded preserves a staged prompt title', () async {
      final workspace = Workspace(
        workspaceId: 'ws-1',
        folders: const [WorkspaceFolder(path: '/proj')],
        createdAt: 1,
        updatedAt: 1,
      );
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [
          TeamMemberConfig(id: 'team-lead', name: 'Lead'),
          TeamMemberConfig(id: 'builder', name: 'Builder'),
        ],
        cli: AgentId('claude'),
      );
      final capturer = _CapturingSessionRepository()
        ..createGate = Completer<void>();
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('ws-1');
      final host = _CapturingHost(
        ChatState(workspaces: [workspace]),
        tabStore: tabStore,
        lifecycle: SessionLifecycleService(
          cliToolRegistry: AgentCatalog.instance,
          storage: fakeHomeStorage(),
          loadPresets: () => const [],
        ),
        sessionRepository: capturer,
      );
      final service = buildSessionLaunchService(
        host: host,
        storage: fakeHomeStorage(),
      );

      const fixedSessionId = 'sess-title-cccccccccccccccc';
      final status = await service.requestCreateAndOpenSession(
        SessionCreateRequest(
          workspace: workspace,
          isPersonal: false,
          team: team,
          member: team.members.first,
          repo: capturer,
          fixedSessionId: fixedSessionId,
        ),
      );
      expect(status, SessionOpenStatus.opened);
      expect(host.appended, hasLength(1));

      await _waitUntil(() => capturer.createCalls.isNotEmpty);

      // Simulate the landing-prompt rename landing before async persistence.
      final provisional = host.appended.single;
      host.applyState(
        host.state.copyWith(
          sessions: [provisional.copyWith(display: 'Fix the landing title')],
        ),
      );

      capturer.createGate!.complete();
      await _waitUntil(() => host.replaced.isNotEmpty);

      final persisted = host.replaced.single;
      expect(persisted.display, 'Fix the landing title');
      expect(
        capturer.renames,
        contains(('sess-title-cccccccccccccccc', 'Fix the landing title')),
      );
    });
  });
}

Future<void> _waitUntil(
  bool Function() done, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final end = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(end)) {
      fail('timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

SessionLaunchCoordinator _coordinatorForStaging({
  required _CapturingHost host,
  required ChatTabStore tabStore,
}) {
  final tabSurface = SessionTabSurfaceCoordinator(
    host: host,
    tabStore: tabStore,
  );
  final scheduler = _RecordingScheduler();
  final coordinator = SessionLaunchCoordinator(
    host: host,
    tabStore: tabStore,
    tabSurface: tabSurface,
    scheduler: scheduler,
    workspaceIndex: () => SessionLaunchWorkspaceIndex(
      workspaces: host.state.workspaces,
      sessions: host.state.sessions,
      usesPosixPaths: false,
    ),
  );
  return coordinator;
}

class _RecordingScheduler implements SessionConnectSchedulerPort {
  final jobs = <SessionConnectJob>[];
  final cancelledSessionIds = <String>[];

  @override
  Future<void> enqueue(
    SessionConnectJob job, {
    bool waitForCompletion = false,
  }) async {
    jobs.add(job);
  }

  @override
  void cancelForSession(String sessionId) {
    cancelledSessionIds.add(sessionId);
  }
}

class _CreateSessionCall {
  const _CreateSessionCall({
    required this.fixedSessionId,
    required this.members,
    required this.memberTargets,
  });

  final String? fixedSessionId;
  final List<SessionMemberBinding>? members;
  final Map<String, String>? memberTargets;
}

class _CapturingSessionRepository extends Fake implements SessionRepository {
  final createCalls = <_CreateSessionCall>[];
  final renames = <(String, String)>[];
  Completer<void>? createGate;

  @override
  Future<void> renameSession(String sessionId, String newName) async {
    renames.add((sessionId, newName));
  }

  @override
  Future<({AppSession session, Workspace workspace})> createSession(
    String workspaceId, {
    String sessionTeam = '',
    SessionPurpose purpose = SessionPurpose.normal,
    String workflowId = '',
    List<TeamMemberConfig> rosterMembers = const [],
    Map<String, AgentId> memberClis = const {},
    AgentId? cli,
    String? provider,
    String? model,
    String? effort,
    String? acpMode,
    Map<String, String> acpConfig = const {},
    String? presetId,
    String? workingDirectory,
    String? fixedSessionId,
    String? expertKey,
    SessionContinueOverrides? continueOverrides,
    List<SessionMemberBinding>? members,
    Map<String, String>? memberTargets,
    Workspace? knownWorkspace,
    MemberAcpSeed memberAcpSeed = alwaysAcpMemberSeed,
    bool acp = false,
    TeamMode teamMode = TeamMode.native,
    LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  }) async {
    createCalls.add(
      _CreateSessionCall(
        fixedSessionId: fixedSessionId,
        members: members,
        memberTargets: memberTargets,
      ),
    );
    await createGate?.future;
    final session = AppSession(
      sessionId: fixedSessionId ?? 'generated',
      workspaceId: workspaceId,
      sessionTeam: sessionTeam,
      members: members ?? const [],
      memberTargets: memberTargets ?? const {},
      protocol: acp ? AgentProtocol.acp : AgentProtocol.tui,
      createdAt: 1,
      updatedAt: 1,
    );
    return (
      session: session,
      workspace:
          knownWorkspace ?? Workspace(workspaceId: workspaceId, createdAt: 1),
    );
  }
}

class _CapturingHost implements SessionLaunchHost {
  _CapturingHost(
    this.state, {
    required ChatTabStore tabStore,
    SessionLifecycleService? lifecycle,
    this.sessionRepository,
  }) : tabStore = tabStore,
       lifecycle =
           lifecycle ??
           SessionLifecycleService(
             cliToolRegistry: AgentCatalog.instance,
             storage: fakeHomeStorage(),
             loadPresets: () => const [],
           ),
       shellFactory = ChatSessionShellFactory(
         executionCapabilities: AgentCatalog.instance.executionCapabilities,
         executableResolver: () => 'true',
         terminalSessionFactory:
             ({required executable, scrollbackLines = 10000}) =>
                 TerminalSession(
                   executionCapabilities:
                       AgentCatalog.instance.executionCapabilities,
                   executable: executable,
                   fs: InMemoryFilesystem(),
                 ),
         defaultTargetResolver: RuntimeTarget.local,
       ),
       sessionRuntime = TabSessionRuntimeCoordinator(
         tabStore: tabStore,
         shellFactory: ChatSessionShellFactory(
           executionCapabilities: AgentCatalog.instance.executionCapabilities,
           executableResolver: () => 'true',
         ),
         globalPresets: () => const [],
         activeTeam: () => null,
         isClosed: () => false,
       );

  ChatState state;

  @override
  ChatDataSnapshot stateSnapshot() => ChatDataSnapshot(
    workspaces: state.workspaces,
    sessions: state.sessions,
    visibleWorkspaces: state.visibleWorkspaces,
    visibleSessions: state.visibleSessions,
  );

  @override
  final SessionDataStore dataStore = SessionDataStore(
    storage: fakeHomeStorage(),
  );

  @override
  void emitSnapshot(ChatDataSnapshot snapshot) {
    state = state.copyWith(
      workspaces: snapshot.workspaces,
      sessions: snapshot.sessions,
      visibleWorkspaces: snapshot.visibleWorkspaces,
      visibleSessions: snapshot.visibleSessions,
    );
  }

  @override
  final ChatTabStore tabStore;

  @override
  final SessionLifecycleService lifecycle;

  @override
  final ChatSessionShellFactory shellFactory;

  @override
  final TabSessionRuntimeCoordinator sessionRuntime;

  @override
  final SessionRepository? sessionRepository;

  final appended = <AppSession>[];
  final replaced = <AppSession>[];

  @override
  bool get isClosed => false;

  @override
  ChatTab? get activeTab => tabStore.activeTab(0);

  @override
  set activeTeam(TeamProfile? team) {}

  void applyState(ChatState next) => state = next;

  @override
  void appendSessionSnapshot(AppSession session) {
    appended.add(session);
    state = state.copyWith(sessions: [...state.sessions, session]);
  }

  @override
  void replaceSessionSnapshot(AppSession session) {
    replaced.add(session);
    final next = <AppSession>[
      for (final s in state.sessions)
        if (s.sessionId == session.sessionId) session else s,
    ];
    if (!next.any((s) => s.sessionId == session.sessionId)) {
      next.add(session);
    }
    state = state.copyWith(sessions: next);
  }

  @override
  void removeSessionSnapshot(String sessionId) {
    state = state.copyWith(
      sessions: [
        for (final s in state.sessions)
          if (s.sessionId != sessionId) s,
      ],
    );
  }

  @override
  void refreshActiveWorkspaceTabs() {}

  @override
  void pushPresenceTarget() {}

  @override
  void updateTabRunning(String tabId) {}

  @override
  void beginSessionConnect(String sessionId) {}

  @override
  void failSessionConnect(
    String sessionId,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {}

  @override
  void finishSessionConnect(String sessionId) {}

  @override
  void clearLaunchError(String sessionId) {}

  @override
  void setLaunchError(String sessionId, String rawMessage) {}

  @override
  void assignSelectedMember(ChatTab tab, String memberId) {
    tab.selectedMemberId = memberId;
  }

  @override
  void selectMember(String memberId, {String? tabScopeId}) {}

  @override
  void closeSessionTab(String sessionId) {}

  @override
  Future<void> loadWorkspaceData(SessionRepository repo) async {}

  @override
  PostFrameScheduler get postFrameScheduler =>
      (VoidCallback cb) => cb();

  @override
  void setPodView(String sessionId, SessionWorkbenchView view) {}

  @override
  bool isSessionConnecting(String sessionId) => false;

  @override
  bool get hasConnectingSession => false;

  @override
  void setMaterializingInFlight(bool value) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) return null;
    if (invocation.isSetter) return null;
    return super.noSuchMethod(invocation);
  }

  @override
  AgentExecutionCapabilities get executionCapabilities =>
      AgentCatalog.instance.executionCapabilities;
}
