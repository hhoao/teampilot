import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../integration/support/session_idle_busy_harness.dart';
import '../support/post_frame_test_harness.dart';
import '../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  test('simple cursor: PTY quiet clears the attention working seat', () async {
    final tmp = await Directory.systemTemp.createTemp('cubit_turn_end_');
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );
    final attention = AgentAttentionCubit(pruneInterval: null);
    final postFrame = PostFrameTestHarness();
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => 'true',
      automationRepository: testAutomationRepository(),
      sessionRepository: repo,
      postFrameScheduler: postFrame.scheduler,
      agentAttentionCubit: attention,
      terminalSessionFactory:
          ({required String executable, int scrollbackLines = 10000}) =>
              RunningConnectedFakeShell(executable: executable),
      storage: fakeHomeStorage(),
    );

    final workspace = await repo.createWorkspace([
      WorkspaceFolder(path: '/tmp'),
    ]);
    final session = (await repo.createSession(
      workspace.workspaceId,
      cli: const AgentId('cursor'),
    )).session;
    await cubit.loadWorkspaceData(repo);
    await cubit.requestOpenSession(
      SessionOpenRequest(
        session: session,
        workspace: workspace,
        repo: repo,
        connectImmediately: false,
      ),
    );
    await drainPendingAsyncWork();
    final tab = cubit.activeTab!;
    final shell = tab.shells.values.single;
    shell.activityTracker.latchBootFrameReadyForTest(
      DateTime.now().subtract(const Duration(seconds: 5)),
    );

    // Stamp working via the cursor agent-status hook (afterAgentResponse),
    // and latch the user turn (submit) so the turn-end edge can fire.
    attention.applyEvent(
      sessionId: session.sessionId,
      memberId: session.sessionId,
      event: const AgentStatusEvent(
        state: AgentSeatAttention.working,
        hookEventName: 'afterAgentResponse',
      ),
      skipPermissions: false,
    );
    shell.markUserTurnStarted();
    cubit.debugTickIdleWatch();
    await drainPendingAsyncWork();
    expect(cubit.state.busySessionIds, contains(session.sessionId));

    // PTY goes quiet → turn-end fallback should clear the seat.
    simulateFingerprintQuietGap(shell);
    cubit.debugTickIdleWatch();
    await drainPendingAsyncWork();

    expect(
      attention.state.attentionFor(
        sessionId: session.sessionId,
        memberId: session.sessionId,
      ),
      isNull,
    );
    expect(cubit.state.busySessionIds, isEmpty);
    _expectUpdatedAtAdvanced(cubit, session);

    await cubit.close();
    await attention.close();
    await postFrame.flush();
    await deleteTempDirBestEffort(tmp);
  });

  test(
    'personal Claude: Stop/done hook ends inTurn when PTY quiet does not',
    () async {
      final tmp = await Directory.systemTemp.createTemp('cubit_turn_end_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final attention = AgentAttentionCubit(pruneInterval: null);
      final postFrame = PostFrameTestHarness();
      final cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
        agentAttentionCubit: attention,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                RunningConnectedFakeShell(executable: executable),
        storage: fakeHomeStorage(),
      );

      final workspace = await repo.createWorkspace([
        WorkspaceFolder(path: '/tmp'),
      ]);
      final session = (await repo.createSession(workspace.workspaceId)).session;
      await cubit.loadWorkspaceData(repo);
      await cubit.requestOpenSession(
        SessionOpenRequest(
          session: session,
          workspace: workspace,
          repo: repo,
          connectImmediately: false,
        ),
      );
      await drainPendingAsyncWork();
      final tab = cubit.activeTab!;
      final memberId = tab.shells.keys.single;
      final shell = tab.shells[memberId]!;
      shell.activityTracker.latchBootFrameReadyForTest(
        DateTime.now().subtract(const Duration(seconds: 5)),
      );

      shell.markUserTurnStarted();
      cubit.debugRecomputeWorkingSessions();
      expect(cubit.state.busySessionIds, contains(session.sessionId));

      attention.applyEvent(
        sessionId: session.sessionId,
        memberId: memberId,
        event: const AgentStatusEvent(
          state: AgentSeatAttention.done,
          hookEventName: 'Stop',
        ),
        skipPermissions: false,
      );
      await drainPendingAsyncWork();

      expect(cubit.state.busySessionIds, isEmpty);
      expect(
        cubit.state.sessionActivities[session.sessionId]!.isReadyToChat,
        isTrue,
      );
      _expectUpdatedAtAdvanced(cubit, session);

      await cubit.close();
      await attention.close();
      await postFrame.flush();
      await deleteTempDirBestEffort(tmp);
    },
  );
}

/// Turn end must bump the session's "last updated", whichever runtime detected
/// it (quiet PTY latch here, hook Stop below).
void _expectUpdatedAtAdvanced(ChatCubit cubit, AppSession before) {
  final after = cubit.state.sessions.firstWhere(
    (s) => s.sessionId == before.sessionId,
  );
  expect(
    after.updatedAt,
    greaterThan(before.updatedAt),
    reason: 'a finished turn must bump the session updatedAt',
  );
}
