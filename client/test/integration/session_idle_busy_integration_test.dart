@Tags(['integration', 'cross-platform'])
library;

import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/models/member_presence.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/chat/team_bus/team_message.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../support/post_frame_test_harness.dart';
import 'support/integration_test_setup.dart';
import 'support/session_idle_busy_harness.dart';
import '../support/in_memory_filesystem.dart';

class _SimpleRunningShell extends TerminalSession {
  _SimpleRunningShell({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isRunning => true;

  @override
  bool get isConnected => true;

  @override
  void dispose() {}
}

void main() {
  setUp(setUpIntegrationAppStorage);
  tearDown(tearDownIntegrationAppStorage);

  group('mixed team session idle/busy (ChatCubit + TeamBus)', () {
    late Directory tmp;
    late SessionRepository repo;
    late ChatCubit cubit;
    late AgentAttentionCubit attention;
    late PostFrameTestHarness postFrame;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('it_idle_busy_mixed_');
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      postFrame = PostFrameTestHarness();
      attention = AgentAttentionCubit(pruneInterval: null);
      cubit = ChatCubit(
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
    });

    tearDown(() async {
      await postFrame.flush();
      await drainPendingAsyncWork();
      await cubit.close();
      await attention.close();
      await drainPendingAsyncWork();
      await deleteTempDirBestEffort(tmp);
    });

    test('session idle when all members at prompt', () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final bus = cubit.activeTab!.teamBus!;

      cubit.debugTickIdleWatch();
      expect(cubit.state.busySessionIds, isEmpty);

      bus.markTurnStarted('worker-1');
      cubit.debugTickIdleWatch();
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        contains(opened.sessionId),
        reason: 'bus in-turn after submit should light the session spinner',
      );

      bus.onMemberIdle('worker-1');
      cubit.debugTickIdleWatch();
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        isEmpty,
        reason: 'turn end should clear session working',
      );
    });

    test('PTY spinner output does not light mixed session working', () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final tab = cubit.activeTab!;

      // All members idle-at-prompt on the bus; PTY would look "busy".
      for (final shell in tab.shells.values) {
        shell.activityTracker.markActive();
      }

      cubit.debugTickIdleWatch();
      expect(
        cubit.state.busySessionIds,
        isEmpty,
        reason:
            'mixed mode must not infer working from PTY bytes (spinner repaint)',
      );

      // Bus in-turn lights the spinner even when PTY is quiet.
      tab.teamBus!.markTurnStarted('team-lead');
      cubit.debugTickIdleWatch();
      await drainPendingAsyncWork();
      expect(cubit.state.busySessionIds, contains(opened.sessionId));
    });

    test(
      'HTTP POST /idle ends Claude mixed bus turn when forceWait is off',
      () async {
        final opened = await openMixedSessionWithShells(
          cubit: cubit,
          repo: repo,
          postFrame: postFrame,
        );
        final bus = cubit.activeTab!.teamBus!;
        final mcp = cubit.teammateBusMcpEndpointForSession(opened.sessionId)!;
        final idle = idleEndpointFromMcp(mcp);

        bus.markTurnStarted('team-lead');
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(cubit.state.busySessionIds, contains(opened.sessionId));

        await postMemberIdle(idle, 'team-lead', sessionId: opened.sessionId);
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(
          bus.isMemberInTurn('team-lead'),
          isFalse,
          reason:
              'mixed forceWait default off: Stop-hook /idle ends the bus turn',
        );
        expect(cubit.state.busySessionIds, isEmpty);
      },
    );

    test(
      'PTY quiet does not end Claude mixed bus turn; Stop/done doorbells mid-turn mail',
      () async {
        final opened = await openMixedSessionWithShells(
          cubit: cubit,
          repo: repo,
          postFrame: postFrame,
        );
        final tab = cubit.activeTab!;
        final bus = tab.teamBus!;
        final worker = opened.workerShell;

        bus.markTurnStarted('worker-1');
        await worker.emitPtyOutput('tool output\r\n');
        cubit.debugTickIdleWatch();
        expect(bus.isMemberInTurn('worker-1'), isTrue);
        expect(worker.ptyInputJoined, isEmpty);

        await bus.send(
          const TeamMessage(
            id: 'mid-turn-ping',
            from: 'team-lead',
            to: 'worker-1',
            content: 'status?',
          ),
        );
        expect(bus.isMemberInTurn('worker-1'), isTrue);
        expect(await bus.unreadCountFor('worker-1'), 1);
        expect(worker.ptyInputJoined, isEmpty);

        worker.simulateQuietGap();
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();

        expect(
          bus.isMemberInTurn('worker-1'),
          isTrue,
          reason: 'Claude mixed: PTY quiet must not end the bus turn',
        );
        expect(cubit.state.busySessionIds, contains(opened.sessionId));
        expect(
          bus.memberById('worker-1')!.doorbelled,
          isFalse,
          reason: 'pending mail waits until Stop/done ends the turn',
        );

        attention.applyEvent(
          sessionId: opened.sessionId,
          memberId: 'worker-1',
          event: const AgentStatusEvent(
            state: AgentSeatAttention.done,
            hookEventName: 'Stop',
          ),
          skipPermissions: false,
        );
        await drainPendingAsyncWork();

        expect(bus.isMemberInTurn('worker-1'), isFalse);
        expect(cubit.state.busySessionIds, isEmpty);
        expect(
          bus.memberById('worker-1')!.doorbelled,
          isTrue,
          reason: 'Stop/done ends the turn; pending mail doorbells at prompt',
        );
      },
    );

    test(
      'PTY quiet does not end Claude mixed bus turn; Stop/done does',
      () async {
        final opened = await openMixedSessionWithShells(
          cubit: cubit,
          repo: repo,
          postFrame: postFrame,
        );
        final bus = cubit.activeTab!.teamBus!;
        final shell = cubit.activeTab!.shells['team-lead']!;

        bus.markTurnStarted('team-lead');
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(
          cubit.state.busySessionIds,
          contains(opened.sessionId),
          reason: 'bus in-turn shows working before PTY quiet',
        );

        shell.activityTracker.notePtyBytes(
          Uint8List.fromList('agent output\n'.codeUnits),
        );
        simulateFingerprintQuietGap(shell);
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(
          bus.isMemberInTurn('team-lead'),
          isTrue,
          reason: 'Claude mixed: PTY quiet must not end the bus turn',
        );
        expect(
          cubit.state.busySessionIds,
          contains(opened.sessionId),
          reason: 'Claude mixed: busy stays after PTY quiet',
        );

        attention.applyEvent(
          sessionId: opened.sessionId,
          memberId: 'team-lead',
          event: const AgentStatusEvent(
            state: AgentSeatAttention.done,
            hookEventName: 'Stop',
          ),
          skipPermissions: false,
        );
        await drainPendingAsyncWork();
        expect(bus.isMemberInTurn('team-lead'), isFalse);
        expect(cubit.state.busySessionIds, isEmpty);
        expect(
          cubit.state.sessionActivities[opened.sessionId]!.isReadyToChat,
          isTrue,
        );
      },
    );

    test('bus turn survives until idleAfter without PTY bytes', () async {
      final opened = await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final bus = cubit.activeTab!.teamBus!;

      bus.markTurnStarted('team-lead');
      cubit.debugTickIdleWatch();
      await drainPendingAsyncWork();
      expect(bus.isMemberInTurn('team-lead'), isTrue);
      expect(
        cubit.state.busySessionIds,
        contains(opened.sessionId),
        reason: 'bus in-turn shows working even without PTY bytes',
      );
    });

    test('bus turn ends when member enters wait_for_message', () async {
      await openMixedSessionWithShells(
        cubit: cubit,
        repo: repo,
        postFrame: postFrame,
      );
      final bus = cubit.activeTab!.teamBus!;

      bus.markTurnStarted('team-lead');
      cubit.debugTickIdleWatch();
      expect(bus.isMemberInTurn('team-lead'), isTrue);

      unawaited(bus.receive('team-lead'));
      await Future<void>.delayed(Duration.zero);
      expect(bus.isWaitingForMessage('team-lead'), isTrue);
      expect(bus.isMemberInTurn('team-lead'), isFalse);
      cubit.debugTickIdleWatch();
      expect(cubit.state.busySessionIds, isEmpty);
    });

    test(
      'member parked in wait_for_message is idle on bus and session',
      () async {
        await openMixedSessionWithShells(
          cubit: cubit,
          repo: repo,
          postFrame: postFrame,
        );
        final bus = cubit.activeTab!.teamBus!;
        final shell = cubit.activeTab!.shells['team-lead']!;

        bus.markTurnStarted('team-lead');
        final waiting = bus.receive('team-lead');
        await Future<void>.delayed(Duration.zero);

        shell.activityTracker.markActive();
        cubit.debugTickIdleWatch();
        expect(
          cubit.state.busySessionIds,
          isEmpty,
          reason: 'wait_for_message parks the member as idle',
        );
        expect(bus.isWaitingForMessage('team-lead'), isTrue);
        expect(bus.isMemberInTurn('team-lead'), isFalse);

        bus
            .memberById('team-lead')!
            .inbox
            .deliver(
              const TeamMessage(
                id: '1',
                from: 'worker-1',
                to: 'team-lead',
                content: 'ping',
              ),
            );
        final batch = await waiting;
        expect(batch, hasLength(1));
      },
    );
  });

  group(
    'mixed wait park clears hook attention (ChatCubit + AgentAttention)',
    () {
      late Directory tmp;
      late SessionRepository repo;
      late ChatCubit cubit;
      late AgentAttentionCubit attention;
      late PostFrameTestHarness postFrame;

      setUp(() async {
        tmp = await Directory.systemTemp.createTemp('it_idle_busy_attn_');
        repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: fakeHomeStorage(),
        );
        postFrame = PostFrameTestHarness();
        attention = AgentAttentionCubit(pruneInterval: null);
        cubit = ChatCubit(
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
      });

      tearDown(() async {
        await postFrame.flush();
        await drainPendingAsyncWork();
        await cubit.close();
        await attention.close();
        await drainPendingAsyncWork();
        await deleteTempDirBestEffort(tmp);
      });

      test(
        'PreToolUse working does not keep spinner after wait_for_message park',
        () async {
          final opened = await openMixedSessionWithShells(
            cubit: cubit,
            repo: repo,
            postFrame: postFrame,
          );
          final bus = cubit.activeTab!.teamBus!;

          // Simulate Claude PreToolUse(wait_for_message) before the tool parks.
          attention.applyEvent(
            sessionId: opened.sessionId,
            memberId: 'team-lead',
            event: const AgentStatusEvent(
              state: AgentSeatAttention.working,
              hookEventName: 'PreToolUse',
              toolName: 'wait_for_message',
            ),
            skipPermissions: false,
          );
          await drainPendingAsyncWork();
          expect(
            cubit.state.busySessionIds,
            contains(opened.sessionId),
            reason: 'hook working lights sidebar before park',
          );

          final waiting = bus.receive('team-lead');
          await Future<void>.delayed(Duration.zero);
          cubit.debugTickIdleWatch();
          await drainPendingAsyncWork();

          expect(bus.isWaitingForMessage('team-lead'), isTrue);
          expect(
            cubit.state.busySessionIds,
            isEmpty,
            reason:
                'bus park must clear hook attention so sidebar matches members',
          );
          expect(
            attention.state.attentionFor(
              sessionId: opened.sessionId,
              memberId: 'team-lead',
            ),
            anyOf(isNull, equals(AgentSeatAttention.done)),
          );

          bus
              .memberById('team-lead')!
              .inbox
              .deliver(
                const TeamMessage(
                  id: '1',
                  from: 'worker-1',
                  to: 'team-lead',
                  content: 'ping',
                ),
              );
          await waiting;
        },
      );
    },
  );

  group('mixed team member presence (MemberPresenceCubit + TeamBus)', () {
    late Directory tmp;
    late SessionRepository repo;
    late ChatCubit chatCubit;
    late MemberPresenceCubit presenceCubit;
    late PostFrameTestHarness postFrame;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('it_idle_busy_presence_');
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      postFrame = PostFrameTestHarness();
      presenceCubit = MemberPresenceCubit(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        storage: fakeHomeStorage(),
      );
      chatCubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) =>
                RunningConnectedFakeShell(executable: executable),
        storage: fakeHomeStorage(),
      );
      bindPresenceForPolling(
        chatCubit: chatCubit,
        presenceCubit: presenceCubit,
      );
    });

    tearDown(() async {
      await postFrame.flush();
      await drainPendingAsyncWork();
      await chatCubit.close();
      await presenceCubit.close();
      await drainPendingAsyncWork();
      await deleteTempDirBestEffort(tmp);
    });

    test('presence idle when bus turn ends even if PTY still active', () async {
      await openMixedSessionWithShells(
        cubit: chatCubit,
        repo: repo,
        postFrame: postFrame,
      );
      final bus = chatCubit.activeTab!.teamBus!;
      final shell = chatCubit.activeTab!.shells['team-lead']!;
      bus.markTurnStarted('team-lead');
      bus.onMemberIdle('team-lead');
      armActivityTracker(shell);
      await postFrame.flush();
      await pumpSchedulerFrames();

      await waitForPresencePoll(cubit: chatCubit);
      await pumpSchedulerFrames();
      await waitUntil(
        () => presenceCubit.state.presence.containsKey('team-lead'),
      );

      expect(bus.isMemberInTurn('team-lead'), isFalse);
      expect(
        presenceCubit.memberPresenceFor('team-lead').availability,
        MemberAvailability.idle,
        reason: 'mixed presence follows TeamBus only',
      );
    });

    test('presence idle at prompt when bus and PTY are both quiet', () async {
      await openMixedSessionWithShells(
        cubit: chatCubit,
        repo: repo,
        postFrame: postFrame,
      );
      await postFrame.flush();
      await pumpSchedulerFrames();

      await waitForPresencePoll(cubit: chatCubit);
      await pumpSchedulerFrames();
      await waitUntil(
        () => presenceCubit.state.presence.containsKey('team-lead'),
      );

      expect(
        presenceCubit.memberPresenceFor('team-lead').availability,
        MemberAvailability.idle,
      );
    });

    test('presence working when member in bus turn', () async {
      await openMixedSessionWithShells(
        cubit: chatCubit,
        repo: repo,
        postFrame: postFrame,
      );
      chatCubit.activeTab!.teamBus!.markTurnStarted('worker-1');
      await postFrame.flush();
      await pumpSchedulerFrames();

      await waitForPresencePoll(cubit: chatCubit);
      await pumpSchedulerFrames();
      await waitUntil(
        () => presenceCubit.state.presence.containsKey('worker-1'),
      );

      expect(
        presenceCubit.memberPresenceFor('worker-1').availability,
        MemberAvailability.working,
      );
      expect(
        presenceCubit.memberPresenceFor('team-lead').availability,
        MemberAvailability.idle,
      );
    });

    test('presence idle when member blocks in wait_for_message', () async {
      await openMixedSessionWithShells(
        cubit: chatCubit,
        repo: repo,
        postFrame: postFrame,
      );
      final bus = chatCubit.activeTab!.teamBus!;
      bus.markTurnStarted('team-lead');
      unawaited(bus.receive('team-lead'));
      await Future<void>.delayed(Duration.zero);
      await postFrame.flush();
      await pumpSchedulerFrames();

      await waitForPresencePoll(cubit: chatCubit);
      await pumpSchedulerFrames();
      await waitUntil(
        () => presenceCubit.state.presence.containsKey('team-lead'),
      );

      expect(
        presenceCubit.memberPresenceFor('team-lead').availability,
        MemberAvailability.idle,
      );
    });
  });

  group('simple mode session idle/busy (no TeamBus)', () {
    late Directory tmp;
    late SessionRepository repo;
    late ChatCubit cubit;
    late AgentAttentionCubit attention;
    late PostFrameTestHarness postFrame;
    final created = <_SimpleRunningShell>[];

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('it_idle_busy_simple_');
      repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      postFrame = PostFrameTestHarness();
      created.clear();
      attention = AgentAttentionCubit(pruneInterval: null);
      cubit = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        sessionRepository: repo,
        postFrameScheduler: postFrame.scheduler,
        agentAttentionCubit: attention,
        terminalSessionFactory:
            ({required String executable, int scrollbackLines = 10000}) {
              final shell = _SimpleRunningShell(executable: executable);
              created.add(shell);
              return shell;
            },
        storage: fakeHomeStorage(),
      );
    });

    tearDown(() async {
      await postFrame.flush();
      await drainPendingAsyncWork();
      await cubit.close();
      await attention.close();
      await drainPendingAsyncWork();
      await deleteTempDirBestEffort(tmp);
    });

    test(
      'send lights Claude working; quiet keeps busy until Stop/done',
      () async {
        final workspace = await repo.createWorkspace([
          WorkspaceFolder(path: '/tmp'),
        ]);
        final session = (await repo.createSession(
          workspace.workspaceId,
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
        final memberId = tab.shells.keys.single;
        final shell = tab.shells[memberId]!;

        cubit.debugTickIdleWatch();
        expect(cubit.state.busySessionIds, isEmpty);

        shell.activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(seconds: 5)),
        );
        shell.markUserTurnStarted();
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(cubit.state.busySessionIds, contains(session.sessionId));

        simulateFingerprintQuietGap(shell);
        cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(
          cubit.state.busySessionIds,
          contains(session.sessionId),
          reason: 'Claude PTY quiet must not clear busy',
        );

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
      },
    );

    test('PTY output alone does not light simple-mode working', () async {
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
      final shell = created.single;

      shell.activityTracker.markActive();
      cubit.debugTickIdleWatch();
      expect(
        cubit.state.busySessionIds,
        isEmpty,
        reason: 'simple mode only lights working after user send',
      );
    });

    test('parallel child activity keeps the parent session working', () async {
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

      // Codex delegates to two concurrent subagents; a PTY-quiet delegation
      // must keep the parent seat working via agent-status hooks alone.
      void lifecycle(String name, String id) => attention.applyEvent(
        sessionId: session.sessionId,
        memberId: 'codex-seat',
        event: AgentStatusEvent(
          state: AgentSeatAttention.working,
          hookEventName: name,
          toolAgentId: id,
        ),
        skipPermissions: true,
      );

      lifecycle('SubagentStart', 'a');
      lifecycle('SubagentStart', 'b');
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        contains(session.sessionId),
        reason: 'delegated children light the session without PTY bytes',
      );

      attention.applyEvent(
        sessionId: session.sessionId,
        memberId: 'codex-seat',
        event: const AgentStatusEvent(
          state: AgentSeatAttention.done,
          hookEventName: 'Stop',
        ),
        skipPermissions: true,
      );
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        contains(session.sessionId),
        reason: 'parent Stop waits while both children still run',
      );

      lifecycle('SubagentStop', 'a');
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        contains(session.sessionId),
        reason: 'one sibling still running keeps the session working',
      );

      lifecycle('SubagentStop', 'b');
      await drainPendingAsyncWork();
      expect(
        cubit.state.busySessionIds,
        isNot(contains(session.sessionId)),
        reason: 'last child stopped after parent completion → idle',
      );
    });
  });
}
