import 'dart:io';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_state.dart';
import 'package:teampilot/services/chat/session/session_create_request.dart';
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/services/chat/session/session_open_status.dart';
import 'package:teampilot/services/chat/session/session_data_store.dart';
import 'package:teampilot/services/chat/launch/session_launch_host.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_continue_overrides.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/launch/session/session_default_materializer.dart';
import 'package:teampilot/services/chat/launch/session/session_launch_coordinator.dart';
import 'package:teampilot/services/chat/launch/session/session_launch_workspace_index.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/session/launch_acp_policy.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';

void main() {
  group('SessionDefaultMaterializer', () {
    test(
      'personal session patches the snapshot without a full reload',
      () async {
        final workspace = Workspace(
          workspaceId: 'ws-1',
          folders: const [WorkspaceFolder(path: '/proj')],
          createdAt: 1,
          updatedAt: 1,
        );
        final host = _MaterializeHost(ChatState(workspaces: [workspace]));
        final launchCoordinator = _RecordingLaunchCoordinator();
        final materializer = SessionDefaultMaterializer(
          host: host,
          coordinator: launchCoordinator,
          workspaceIndex: () => SessionLaunchWorkspaceIndex(
            workspaces: host.state.workspaces,
            sessions: host.state.sessions,
            usesPosixPaths: false,
          ),
          isTabsEmpty: () => true,
          activeBucketKey: () => 'ws-1',
        );
        final repo = _MaterializeRepo();
        final newSession = AppSession(
          sessionId: 'sess-new',
          workspaceId: 'ws-1',
          createdAt: 2,
          updatedAt: 2,
        );
        repo.created = (
          session: newSession,
          workspace: workspace.copyWith(sessionIds: const ['sess-new']),
        );

        await materializer.materializePersonalSession(
          workspace,
          repo,
          connectImmediately: false,
        );

        expect(repo.createCalls, 1);
        expect(
          host.loadWorkspaceDataCalls,
          0,
          reason: 'materializer must not rescan after create',
        );
        expect(launchCoordinator.openedSessionIds, ['sess-new']);
        expect(host.emitted, isNotEmpty);
        final last = host.emitted.last;
        expect(last.sessions.map((s) => s.sessionId), contains('sess-new'));
        expect(last.workspaces.single.sessionIds, contains('sess-new'));
      },
    );

    test('team session patches the snapshot without a full reload', () async {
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
          TeamMemberConfig(id: 'lead', name: 'Lead'),
          TeamMemberConfig(id: 'builder', name: 'Builder'),
        ],
        cli: AgentId('claude'),
      );
      final host = _MaterializeHost(ChatState(workspaces: [workspace]));
      final launchCoordinator = _RecordingLaunchCoordinator();
      final materializer = SessionDefaultMaterializer(
        host: host,
        coordinator: launchCoordinator,
        workspaceIndex: () => SessionLaunchWorkspaceIndex(
          workspaces: host.state.workspaces,
          sessions: host.state.sessions,
          usesPosixPaths: false,
        ),
        isTabsEmpty: () => true,
        activeBucketKey: () => 'ws-1',
      );
      final repo = _MaterializeRepo();
      final newSession = AppSession(
        sessionId: 'sess-team',
        workspaceId: 'ws-1',
        sessionTeam: 'team-1',
        createdAt: 2,
        updatedAt: 2,
      );
      repo.created = (
        session: newSession,
        workspace: workspace.copyWith(sessionIds: const ['sess-team']),
      );

      await materializer.materializeTeamSession(
        team,
        repo,
        connectImmediately: false,
        memberForInitialShell: team.members.first,
        workspaceCwd: '/proj',
      );

      expect(repo.createCalls, 1);
      expect(repo.lastSessionTeam, 'team-1');
      expect(
        host.loadWorkspaceDataCalls,
        0,
        reason: 'materializer must not rescan after create',
      );
      expect(launchCoordinator.openedSessionIds, ['sess-team']);
      expect(host.emitted, isNotEmpty);
      final last = host.emitted.last;
      expect(last.sessions.map((s) => s.sessionId), contains('sess-team'));
      expect(last.workspaces.single.sessionIds, contains('sess-team'));
    });

    test(
      'mixed local Gemini materialize persists binding.isAcp and keeps session.isAcp false',
      () async {
        final tmp = await Directory.systemTemp.createTemp(
          'fs_materialize_member_acp_',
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
        const team = TeamProfile(
          id: 'team-1',
          name: 'Team',
          teamMode: TeamMode.mixed,
          cli: AgentId('gemini'),
          members: [
            TeamMemberConfig(id: 'gem', name: 'Gem', cli: AgentId('gemini')),
          ],
        );
        final host = _MaterializeHost(ChatState(workspaces: [workspace]));
        final materializer = SessionDefaultMaterializer(
          host: host,
          coordinator: _RecordingLaunchCoordinator(),
          workspaceIndex: () => SessionLaunchWorkspaceIndex(
            workspaces: host.state.workspaces,
            sessions: host.state.sessions,
            usesPosixPaths: false,
          ),
          isTabsEmpty: () => true,
          activeBucketKey: () => workspace.workspaceId,
        );

        await materializer.materializeTeamSession(
          team,
          repo,
          connectImmediately: false,
          memberForInitialShell: team.members.first,
          workspaceCwd: '/proj',
        );

        final loaded = await repo.loadSessionsForWorkspace(
          workspace.workspaceId,
        );
        expect(loaded, hasLength(1));
        expect(loaded.single.isAcp, isFalse);
        expect(loaded.single.members.single.cli, const AgentId('gemini'));
        expect(loaded.single.members.single.isAcp, isTrue);
      },
    );
  });
}

class _RecordingLaunchCoordinator implements SessionLaunchIntentPort {
  final openedSessionIds = <String>[];

  @override
  Future<SessionOpenStatus> createAndOpen(SessionCreateRequest request) async =>
      SessionOpenStatus.opened;

  @override
  Future<SessionOpenStatus> open(
    SessionOpenRequest request, {
    LaunchReason reason = LaunchReason.openExisting,
    bool waitForCompletion = false,
  }) async {
    openedSessionIds.add(request.session.sessionId);
    return SessionOpenStatus.opened;
  }

  @override
  Future<void> openMember(
    TeamProfile team,
    TeamMemberConfig member, {
    SessionRepository? repo,
    String? workspaceCwd,
  }) async {}
}

class _MaterializeHost implements SessionLaunchHost {
  _MaterializeHost(this.state)
    : lifecycle = SessionLifecycleService(
        cliToolRegistry: AgentCatalog.instance,
        loadPresets: () => const [],
        storage: fakeHomeStorage(),
      );

  ChatState state;

  @override
  final SessionLifecycleService lifecycle;

  @override
  bool get isClosed => false;

  @override
  SessionDataStore get dataStore => _dataStore;
  final SessionDataStore _dataStore = SessionDataStore(
    storage: fakeHomeStorage(),
  );

  final emitted = <ChatDataSnapshot>[];
  int loadWorkspaceDataCalls = 0;

  @override
  ChatDataSnapshot stateSnapshot() => ChatDataSnapshot(
    workspaces: state.workspaces,
    sessions: state.sessions,
    visibleWorkspaces: state.visibleWorkspaces,
    visibleSessions: state.visibleSessions,
  );

  @override
  void emitSnapshot(ChatDataSnapshot snapshot) {
    emitted.add(snapshot);
    state = state.copyWith(
      workspaces: snapshot.workspaces,
      sessions: snapshot.sessions,
      visibleWorkspaces: snapshot.visibleWorkspaces,
      visibleSessions: snapshot.visibleSessions,
    );
  }

  @override
  void appendSessionSnapshot(AppSession session) {
    emitSnapshot(_dataStore.appendSession(stateSnapshot(), session));
  }

  @override
  Future<void> loadWorkspaceData(SessionRepository repo) async {
    loadWorkspaceDataCalls++;
  }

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

class _MaterializeRepo extends Fake implements SessionRepository {
  ({AppSession session, Workspace workspace})? created;
  int createCalls = 0;
  String? lastSessionTeam;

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
    createCalls++;
    lastSessionTeam = sessionTeam;
    return created!;
  }
}
