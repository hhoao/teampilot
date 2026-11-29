import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/repositories/session_repository.dart';

import '../../integration/support/session_idle_busy_harness.dart';
import '../../support/fake_terminal_session.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/rust_lib_test_init.dart';
import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  setUpAll(initRustLibForTests);
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  late Directory tmp;
  late SessionRepository repo;
  late ChatCubit cubit;
  late PostFrameTestHarness postFrame;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('it_lazy_spawn_');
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
      sessionRepository: repo,
      postFrameScheduler: postFrame.scheduler,
      teamById: (teamId) async =>
          teamId == kIdleBusyMixedTeam.id ? kIdleBusyMixedTeam : null,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) =>
              FakeTerminalSession(
                executable: executable,
                scrollbackLines: scrollbackLines,
                fs: InMemoryFilesystem(),
              ),
      storage: testHomeStorage,
    );
  });

  tearDown(() async {
    await postFrame.flush();
    await drainPendingAsyncWork();
    await cubit.close();
    await drainPendingAsyncWork();
    await deleteTempDirBestEffort(tmp);
  });

  test(
    'deferred team open installs TeamBus before lazy member spawning',
    () async {
      await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );

      expect(
        cubit.activeTab?.teamBus,
        isNotNull,
        reason:
            'connectImmediately:false must still run deferred team preparation',
      );
    },
  );

  test(
    'selecting a declared member with terminal view shown spawns it',
    () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final tab = cubit.activeTab!;
      // Model a reclaimed/declared worker: no live shell.
      tab.detachShell('worker-1');
      tab.reclaimedMemberIds.add('worker-1');
      tab.workbenchView = SessionWorkbenchView.terminal;
      tab.persistedSession = (await repo.loadSessions()).firstWhere(
        (s) => s.sessionId == opened.sessionId,
      );

      cubit.selectMember('worker-1');
      expect(tab.selectedMemberId, 'worker-1');
      await drainPendingAsyncWork();

      expect(
        tab.membersPendingConnect,
        contains('worker-1'),
        reason:
            'selecting a non-running member in the terminal view must spawn it',
      );
    },
  );

  test(
    'setSessionWorkbenchView(terminal) spawns the selected member',
    () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final tab = cubit.activeTab!;
      tab.detachShell('team-lead');
      tab.reclaimedMemberIds.add('team-lead');
      tab.workbenchView = SessionWorkbenchView.chat;
      tab.selectedMemberId = 'team-lead';
      tab.persistedSession = (await repo.loadSessions()).firstWhere(
        (s) => s.sessionId == opened.sessionId,
      );

      cubit.setSessionWorkbenchView(
        opened.sessionId,
        SessionWorkbenchView.terminal,
      );
      await drainPendingAsyncWork();

      expect(
        tab.membersPendingConnect,
        contains('team-lead'),
        reason:
            'switching to terminal view for a non-running member must spawn it',
      );
    },
  );

  test(
    'lazy terminal restore starts a member without changing current selection',
    () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final tab = cubit.activeTab!;
      tab.detachShell('worker-1');
      tab.reclaimedMemberIds.add('worker-1');
      tab.workbenchView = SessionWorkbenchView.terminal;
      tab.selectedMemberId = 'team-lead';
      tab.persistedSession = (await repo.loadSessions()).firstWhere(
        (s) => s.sessionId == opened.sessionId,
      );

      await cubit.ensureMemberTerminalForView(opened.sessionId, 'worker-1');
      await drainPendingAsyncWork();

      expect(tab.selectedMemberId, 'team-lead');
      expect(tab.membersPendingConnect, contains('worker-1'));
    },
  );
}
