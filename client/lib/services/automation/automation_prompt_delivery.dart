import 'dart:async';

import '../../cubits/chat_cubit.dart';
import '../../models/app_session.dart';
import '../chat/launch/session/seat_prompt_delivery.dart';
import '../chat/send/send_channels.dart';
import '../chat/send/send_intent.dart';
import '../chat/send/send_ports.dart';
import '../chat/send/send_transaction.dart';
import '../chat/send/send_transcript_probe.dart';

/// Result of one automation prompt delivery.
class AutomationDeliveryOutcome {
  const AutomationDeliveryOutcome.delivered() : delivered = true, reason = null;

  const AutomationDeliveryOutcome.failed(this.reason) : delivered = false;

  final bool delivered;

  /// Diagnostic code stored on [AutomationRun.error]; never user-facing copy.
  final String? reason;
}

/// Resolves the ACP sender for one seat; null means "no runtime attached".
typedef AutomationAcpSendResolver = AcpPromptSend? Function();

/// Prompt-acceptance readiness of the ACP runtime behind [AutomationAcpSendResolver].
enum AutomationAcpReadiness {
  /// No cubit attached yet (activation may still create one).
  missing,

  /// Cubit attached, agent handshake still in flight. `sendPrompt` would queue
  /// the prompt and silently drop it if the handshake then fails.
  launching,

  /// Cubit in [AcpChatPhase.ready] or [AcpChatPhase.idle] — prompts are sent
  /// straight to the agent.
  ready,

  /// Cubit ended (launch failure / process exit); prompts are refused.
  ended,
}

/// Reads the current [AutomationAcpReadiness] for one seat.
typedef AutomationAcpReadinessResolver = AutomationAcpReadiness Function();

/// Delivers one automation prompt to [memberId], activating a missing ACP
/// runtime once before giving up.
///
/// ACP delivery waits for a prompt-accepting phase ([AutomationAcpReadiness.ready])
/// before sending. A prompt queued behind `launching` is dropped by the cubit
/// on a failed handshake, so returning `delivered` for it would be a lie.
///
/// Failure reasons (diagnostic only):
/// - `acp_activation_failed` — [activateAcp] threw or exceeded [activationTimeout].
/// - `acp_runtime_unavailable` — no cubit attached, or the runtime never became
///   prompt-ready before [activationTimeout] elapsed.
/// - `acp_prompt_rejected` — the runtime ended, or `sendPrompt` refused the turn.
/// - `pty_submit_failed` — the PTY seam did not confirm the write.
Future<AutomationDeliveryOutcome> deliverAutomationPrompt({
  required AppSession session,
  required String memberId,
  required String message,
  required AutomationAcpSendResolver acpSend,
  required AutomationAcpReadinessResolver acpReadiness,
  required Future<void> Function() activateAcp,
  required SeatPtySubmit ptySubmit,
  ChatCubit? chat,
  Duration activationTimeout = const Duration(seconds: 30),
  Duration pollInterval = const Duration(milliseconds: 50),
}) async {
  if (!seatUsesAcp(session, memberId)) {
    return _deliver(
      chat: chat,
      session: session,
      memberId: memberId,
      message: message,
      acpSend: null,
      ptySubmit: ptySubmit,
    );
  }

  var readiness = acpReadiness();
  if (readiness == AutomationAcpReadiness.missing) {
    try {
      // A hung activation must not hold the serialized scheduler queue.
      await activateAcp().timeout(activationTimeout);
    } on Object {
      return const AutomationDeliveryOutcome.failed('acp_activation_failed');
    }
    readiness = await _awaitReadiness(
      acpReadiness,
      (current) => current != AutomationAcpReadiness.missing,
      timeout: activationTimeout,
      pollInterval: pollInterval,
    );
    if (readiness == AutomationAcpReadiness.missing) {
      return const AutomationDeliveryOutcome.failed('acp_runtime_unavailable');
    }
  }

  readiness = await _awaitReadiness(
    acpReadiness,
    (current) =>
        current == AutomationAcpReadiness.ready ||
        current == AutomationAcpReadiness.ended,
    timeout: activationTimeout,
    pollInterval: pollInterval,
  );
  if (readiness == AutomationAcpReadiness.ended) {
    return const AutomationDeliveryOutcome.failed('acp_prompt_rejected');
  }
  if (readiness != AutomationAcpReadiness.ready) {
    // Still `launching` when the cap elapsed: never queue a prompt we cannot
    // confirm.
    return const AutomationDeliveryOutcome.failed('acp_runtime_unavailable');
  }

  final send = acpSend();
  if (send == null) {
    return const AutomationDeliveryOutcome.failed('acp_runtime_unavailable');
  }
  return _deliver(
    chat: chat,
    session: session,
    memberId: memberId,
    message: message,
    acpSend: send,
    ptySubmit: ptySubmit,
  );
}

/// Delivers through the send transaction when a cubit is wired; the legacy
/// seat seam remains for headless callers without one.
Future<AutomationDeliveryOutcome> _deliver({
  required ChatCubit? chat,
  required AppSession session,
  required String memberId,
  required String message,
  required AcpPromptSend? acpSend,
  required SeatPtySubmit ptySubmit,
}) async {
  final usesAcp = seatUsesAcp(session, memberId);
  final cubit = chat;
  if (cubit == null) {
    return _outcome(
      await deliverSeatPrompt(
        session: session,
        memberId: memberId,
        message: message,
        acpSend: acpSend,
        ptySubmit: ptySubmit,
      ),
    );
  }
  final tx = cubit.beginSend(
    SendIntent(
      workspaceId: session.workspaceId,
      sessionId: session.sessionId,
      memberId: memberId,
      text: message,
      origin: SendOrigin.automation,
      channelHint: usesAcp ? SendChannelKind.acp : SendChannelKind.pty,
    ),
    SendPorts(
      session: const _AutomationSendSessionPort(),
      channel: usesAcp
          ? AcpSendChannel(
              (tx) => acpSend?.call(tx.intent.text) ?? false,
            )
          : PtySendChannel((tx) async {
              final id = await ptySubmit(
                session.sessionId,
                memberId,
                tx.intent.text,
              );
              return id != null && id.trim().isNotEmpty;
            }),
      // Headless: the row is dismissed below instead of waiting for a
      // transcript the automation run does not own.
      transcript: SendTranscriptProbe(hasLanded: (_) async => false),
    ),
  );
  final phase = await cubit.awaitSendAccepted(session.sessionId, tx.id);
  final failure = cubit
      .podRuntime(session.sessionId)
      ?.sendStore
      ?.state
      .byId(tx.id)
      ?.failure
      ?.code;
  cubit.dismissSend(session.sessionId, tx.id);
  if (phase == SendPhase.failed) {
    return AutomationDeliveryOutcome.failed(
      switch (failure) {
        SendFailureCode.connect => 'acp_activation_failed',
        SendFailureCode.delivery =>
          usesAcp ? 'acp_prompt_rejected' : 'pty_submit_failed',
        _ => 'send_failed',
      },
    );
  }
  if (phase == SendPhase.accepted || phase == SendPhase.landed) {
    return const AutomationDeliveryOutcome.delivered();
  }
  return const AutomationDeliveryOutcome.failed('send_cancelled');
}

class _AutomationSendSessionPort implements SendSessionPort {
  const _AutomationSendSessionPort();

  @override
  Future<void> ensureSession(SendTransaction tx) async {}

  @override
  Future<void> ensureConnected(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {}
}

Future<AutomationAcpReadiness> _awaitReadiness(
  AutomationAcpReadinessResolver read,
  bool Function(AutomationAcpReadiness readiness) done, {
  required Duration timeout,
  required Duration pollInterval,
}) async {
  final deadline = DateTime.now().add(timeout);
  var readiness = read();
  while (!done(readiness) && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(pollInterval);
    readiness = read();
  }
  return readiness;
}

AutomationDeliveryOutcome _outcome(SeatPromptDeliveryResult result) =>
    switch (result) {
      SeatPromptDeliveryResult.delivered =>
        const AutomationDeliveryOutcome.delivered(),
      SeatPromptDeliveryResult.runtimeUnavailable =>
        const AutomationDeliveryOutcome.failed('acp_runtime_unavailable'),
      SeatPromptDeliveryResult.rejected =>
        const AutomationDeliveryOutcome.failed('acp_prompt_rejected'),
      SeatPromptDeliveryResult.ptyUnconfirmed =>
        const AutomationDeliveryOutcome.failed('pty_submit_failed'),
    };
