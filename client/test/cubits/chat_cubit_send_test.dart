import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';

import '../support/post_frame_test_harness.dart';

void main() {
  late ChatCubit cubit;

  setUp(() {
    setUpTestAppStorage();
    cubit = testChatCubit(executableResolver: () => 'true');
  });

  tearDown(() async {
    await cubit.close();
    tearDownTestAppStorage();
  });

  test('beginSend creates a submitted transaction before any await', () {
    final tx = cubit.beginSend(
      const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
      SendPorts(
        session: _NoopSession(),
        channel: _NoopChannel(),
        transcript: _NoopTranscript(),
      ),
    );

    expect(tx.phase, SendPhase.submitted);
    expect(cubit.podRuntime('s1')!.state.sends.byId(tx.id), tx);
    expect(cubit.podFor('s1')!.phase, SessionPhase.provisioning);
  });

  test('a failed send settles and moves the pod to error', () async {
    final tx = cubit.beginSend(
      const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
      SendPorts(
        session: _FailSession(),
        channel: _NoopChannel(),
        transcript: _NoopTranscript(),
      ),
    );

    expect(await cubit.awaitSendSettled('s1', tx.id), SendPhase.failed);
    await Future<void>.delayed(Duration.zero);
    expect(cubit.podFor('s1')!.phase, SessionPhase.error);
  });

  test('retry re-enters provisioning', () async {
    final tx = cubit.beginSend(
      const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
      SendPorts(
        session: _FailSession(),
        channel: _NoopChannel(),
        transcript: _NoopTranscript(),
      ),
    );
    expect(await cubit.awaitSendSettled('s1', tx.id), SendPhase.failed);

    cubit.retrySend(
      's1',
      tx.id,
      ports: SendPorts(
        session: _NoopSession(),
        channel: _NoopChannel(),
        transcript: _NoopTranscript(),
      ),
    );

    expect(cubit.podFor('s1')!.phase, SessionPhase.provisioning);
  });
  test('a pod seeded without a workspace is re-rooted when it is known', () {
    final stale = cubit.ensurePodRuntime('s1');
    expect(stale.workspaceId, isEmpty);

    final repaired = cubit.ensurePodRuntime('s1', workspaceId: 'ws');

    expect(identical(repaired, stale), isFalse);
    expect(repaired.workspaceId, 'ws');
  });

  test('reopening a session restores its landed worktree row', () async {
    final store = cubit.ensurePodRuntime('s1', workspaceId: 'ws').sendStore!;
    final tx = store.begin(
      const SendIntent(
        workspaceId: 'ws',
        sessionId: 's1',
        memberId: 'team-lead',
        text: 'hello',
        origin: SendOrigin.landing,
      ),
    );
    store.transition(
      tx.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.creating),
    );
    store.transition(
      tx.id,
      SendPhase.launching,
      worktree: const SendWorktreeStep(phase: SendWorktreePhase.created),
    );
    store.transition(tx.id, SendPhase.delivering);
    store.transition(tx.id, SendPhase.accepted);
    store.transition(tx.id, SendPhase.landed);
    await store.persist();

    // Closing the session tab disposes its pod; reopening must re-read the
    // journal instead of showing an empty send state.
    await cubit.disposePod('s1');
    expect(cubit.podRuntime('s1'), isNull);

    final reopened = cubit.ensurePodRuntime('s1', workspaceId: 'ws');
    await reopened.sendStore!.restoreWithRecovery(
      hasLanded: (_) async => true,
    );

    final row = reopened.state.sends.transactions.single;
    expect(row.phase, SendPhase.landed);
    expect(row.worktree.phase, SendWorktreePhase.created);
  });
}


class _FailSession implements SendSessionPort {
  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    throw StateError('connect failed');
  }
}

class _NoopSession implements SendSessionPort {
  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}

class _NoopChannel implements SendChannel {
  @override
  SendChannelKind get kind => SendChannelKind.acp;

  @override
  Future<SendChannelResult> deliver(SendTransaction tx) async =>
      const SendChannelResult(accepted: true);
}

class _NoopTranscript implements SendTranscriptPort {
  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async => false;

  @override
  Future<bool> hasLanded(SendTransaction tx) async => false;
}
