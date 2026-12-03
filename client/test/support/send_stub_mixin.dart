import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/session/session_pod.dart';
import 'package:teampilot/services/chat/send/send_intent.dart';
import 'package:teampilot/services/chat/send/send_ports.dart';
import 'package:teampilot/services/chat/send/send_transaction.dart';
import 'package:mocktail/mocktail.dart';

/// Runs `beginSend`/`awaitSendAccepted` against the real channel without the
/// journal, so widget tests exercise the transaction entry instead of a
/// journal-less fallback.
mixin SendStub on Mock implements ChatCubit {
  final _sendPhases = <String, Completer<SendPhase>>{};
  var _sendSeq = 0;
  final _pods = <String, SessionPod>{};
  final _podRegistry = ChangeNotifier();

  @override
  Listenable get podRegistry => _podRegistry;

  // The real cubit seeds a pod when the chat surface binds a seat. Tests use
  // journal-less pods (no send store, no History store) so the view keeps the
  // AiHistoryCubit fallback it stubbed.
  @override
  SessionPod ensurePodRuntime(String sessionId, {String? workspaceId}) =>
      _pods.putIfAbsent(
        sessionId,
        () => SessionPod(
          sessionId: sessionId,
          workspaceId: workspaceId ?? '',
        ),
      );

  @override
  SessionPod? podRuntime(String sessionId) => _pods[sessionId];

  @override
  SessionPodState? podFor(String sessionId) => _pods[sessionId]?.state;

  @override
  SendTransaction beginSend(SendIntent intent, SendPorts ports, {String? id}) {
    final tx = SendTransaction(
      id: id ?? 'test-tx-${++_sendSeq}',
      intent: intent,
      channel: intent.channelHint ?? SendChannelKind.acp,
      phase: SendPhase.submitted,
      createdAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    );
    final settled = Completer<SendPhase>();
    _sendPhases[tx.id] = settled;
    unawaited(() async {
      final result = await ports.channel.deliver(tx);
      settled.complete(
        result.accepted ? SendPhase.accepted : SendPhase.failed,
      );
    }());
    return tx;
  }

  @override
  Future<SendPhase> awaitSendAccepted(String sessionId, String id) =>
      _sendPhases[id]?.future ?? Future.value(SendPhase.failed);
}
