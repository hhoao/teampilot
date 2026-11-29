import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/expert_hub/builtin_member_templates.dart';
import 'package:teampilot/services/expert_hub/expert_hub_catalog.dart';
import 'package:teampilot/services/expert_hub/expert_member_materializer.dart';
import 'package:teampilot/services/storage/launch_profile_provisioner.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../support/fake_terminal_session.dart';
import '../../support/fixed_resume_lifecycle_service.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

/// Materializes a roster from the built-in expert catalog (test-local snapshot).
TeamProfile _withBuiltinMembers(TeamProfile team) =>
    ExpertMemberMaterializer.materializeTeam(
      team,
      MemberCatalogSnapshot({for (final m in builtinExpertMembers()) m.key: m}),
    );

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  test(
    'disconnectMemberShell targets arbitrary session member, not only active',
    () async {
      final team = _withBuiltinMembers(
        TeamProfile(
          id: LaunchProfileProvisioner.defaultNativeTeamId,
          name: 'Team',
          roster: TeamMemberNaming.defaultRoster(),
        ),
      );
      final tmp = await Directory.systemTemp.createTemp('disconnect_member_');
      addTearDown(() => deleteTempDirBestEffort(tmp));
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: testHomeStorage,
      );
      final workspace = await repo.createWorkspace([
        const WorkspaceFolder(path: '/work'),
      ]);
      final sessionA = (await repo.createSession(
        workspace.workspaceId,
        sessionTeam: team.id,
        rosterMembers: team.members,
        memberClis: {
          for (final m in team.members) m.id: const AgentId('claude'),
        },
      )).session;
      final sessionB = (await repo.createSession(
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
        sessionRepository: repo,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                FakeTerminalSession(
                  executable: executable,
                  scrollbackLines: scrollbackLines,
                  fs: InMemoryFilesystem(),
                ),
        postFrameScheduler: postFrame.scheduler,
        lifecycleService: FixedResumeLifecycleService(resume: false),
        storage: testHomeStorage,
      );
      addTearDown(() => tearDownChatCubitWithSessionPersist(cubit, postFrame));
      await cubit.loadWorkspaceData(repo);
      cubit.activateWorkspaceTab(
        workspaceTabKey: workspace.workspaceId,
        scopeSessionsToSelectedTeam: false,
      );

      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: sessionA,
          team: team,
          member: team.members.first,
          repo: repo,
        ),
      );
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

      final tabA = cubit.tabStore.getOpenTabBySessionId(sessionA.sessionId)!;
      final tabB = cubit.tabStore.getOpenTabBySessionId(sessionB.sessionId)!;
      final memberId = team.members.first.id;

      final shellA = FakeTerminalSession(
        executable: 'bin-a',
        fs: InMemoryFilesystem(),
      );
      final shellB = FakeTerminalSession(
        executable: 'bin-b',
        fs: InMemoryFilesystem(),
      );
      shellA.connect(workingDirectory: '/work');
      shellB.connect(workingDirectory: '/work');
      tabA.attachShell(memberId, shellA);
      tabB.attachShell(memberId, shellB);
      tabA.selectedMemberId = memberId;
      tabB.selectedMemberId = memberId;

      // A is the first open tab, so the active-tab fallback resolves to A;
      // Resource Manager kill must still hit B.
      expect(cubit.activeTab?.info.id, sessionA.sessionId);
      expect(shellA.isRunning, isTrue);
      expect(shellB.isRunning, isTrue);

      // The workbench body listens to the pod; the kill must notify it so
      // B's dead terminal swaps to the not-started placeholder instead of
      // staying mounted as an unresponsive surface.
      final pod = cubit.podRuntime(sessionB.sessionId)!;
      var podNotifications = 0;
      pod.addListener(() => podNotifications++);

      cubit.disconnectMemberShell(sessionB.sessionId, memberId);

      expect(shellB.isRunning, isFalse);
      expect(shellA.isRunning, isTrue);
      expect(tabB.shells.containsKey(memberId), isTrue);
      expect(
        podNotifications,
        greaterThan(0),
        reason: 'pod listeners re-read terminal liveness after the kill',
      );
    },
  );
}
