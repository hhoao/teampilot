@Tags(['integration'])
library;

import 'package:teampilot/services/host/agent_catalog.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../support/post_frame_test_harness.dart';
import '../support/integration_test_setup.dart';
import '../support/session_idle_busy_harness.dart';
import 'turn_completion_harness.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  setUp(setUpIntegrationAppStorage);
  tearDown(tearDownIntegrationAppStorage);

  final allCli = [
    const AgentId('claude'),
    const AgentId('flashskyai'),
    const AgentId('codex'),
    const AgentId('opencode'),
    const AgentId('cursor'),
  ];

  final doneEvent = {
    const AgentId('claude'): 'Stop',
    const AgentId('flashskyai'): 'Stop',
    const AgentId('codex'): 'Stop',
    const AgentId('opencode'): 'session.idle',
    const AgentId('cursor'): 'stop',
  };

  for (final cli in allCli) {
    test('$cli: done event clears working', () async {
      final tmp = await Directory.systemTemp.createTemp('tc_simple_');
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: tmp.path,
        storage: fakeHomeStorage(),
      );
      final postFrame = PostFrameTestHarness();
      final opened = await openSimpleTurnSession(
        cli: cli,
        repo: repo,
        postFrame: postFrame,
      );
      stampWorking(opened.attention, opened.sessionId, opened.sessionId);
      await drainPendingAsyncWork();
      expect(opened.cubit.state.busySessionIds, contains(opened.sessionId));

      stampDone(
        opened.attention,
        opened.sessionId,
        opened.sessionId,
        doneEventName: doneEvent[cli]!,
      );
      await drainPendingAsyncWork();
      expect(opened.cubit.state.busySessionIds, isEmpty);
      await opened.cubit.close();
      await opened.attention.close();
      await deleteTempDirBestEffort(tmp);
    });

    test(
      '$cli: PTY-quiet fallback clears working only for fallback CLIs',
      () async {
        final tmp = await Directory.systemTemp.createTemp('tc_simple_');
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: fakeHomeStorage(),
        );
        final postFrame = PostFrameTestHarness();
        final opened = await openSimpleTurnSession(
          cli: cli,
          repo: repo,
          postFrame: postFrame,
        );
        stampWorking(opened.attention, opened.sessionId, opened.sessionId);
        opened.shell.markUserTurnStarted();
        opened.cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();
        expect(opened.cubit.state.busySessionIds, contains(opened.sessionId));

        simulateFingerprintQuietGap(opened.shell);
        opened.cubit.debugTickIdleWatch();
        await drainPendingAsyncWork();

        final shouldClear = {
          const AgentId('claude'): false,
          const AgentId('flashskyai'): false,
          const AgentId('codex'): false,
          const AgentId('opencode'): false,
          const AgentId('cursor'): true,
        }[cli]!;
        expect(
          opened.cubit.state.busySessionIds.isEmpty,
          shouldClear,
          reason: '$cli requiresPtyFallback=$shouldClear',
        );
        await opened.cubit.close();
        await opened.attention.close();
        await deleteTempDirBestEffort(tmp);
      },
    );
  }

  test('PTY-quiet fallback never clears a waiting seat', () async {
    final tmp = await Directory.systemTemp.createTemp('tc_wait_');
    final repo = SessionRepository(
      registry: AgentCatalog.instance,
      rootDir: tmp.path,
      storage: fakeHomeStorage(),
    );
    final postFrame = PostFrameTestHarness();
    final opened = await openSimpleTurnSession(
      cli: const AgentId('cursor'),
      repo: repo,
      postFrame: postFrame,
    );
    // waiting (permission) seat
    opened.attention.applyEvent(
      sessionId: opened.sessionId,
      memberId: opened.sessionId,
      event: const AgentStatusEvent(
        state: AgentSeatAttention.waiting,
        hookEventName: 'PermissionRequest',
      ),
      skipPermissions: false,
    );
    opened.shell.markUserTurnStarted();
    await drainPendingAsyncWork();
    simulateFingerprintQuietGap(opened.shell);
    opened.cubit.debugTickIdleWatch();
    await drainPendingAsyncWork();
    expect(
      opened.attention.state.attentionFor(
        sessionId: opened.sessionId,
        memberId: opened.sessionId,
      ),
      AgentSeatAttention.waiting,
    );
    await opened.cubit.close();
    await opened.attention.close();
    await deleteTempDirBestEffort(tmp);
  });
}
