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
