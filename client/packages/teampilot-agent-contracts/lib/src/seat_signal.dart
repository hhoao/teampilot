import 'seat_interaction.dart';

sealed class SeatSignal {}

final class SeatReadySignal implements SeatSignal {
  const SeatReadySignal({this.nativeSessionId});

  final String? nativeSessionId;
}

final class PromptAcknowledgedSignal implements SeatSignal {
  const PromptAcknowledgedSignal({
    required this.deliveryId,
    this.nativeRequestId,
  });

  final String deliveryId;
  final String? nativeRequestId;
}

final class TurnStartedSignal implements SeatSignal {
  const TurnStartedSignal({required this.deliveryId});

  final String deliveryId;
}

final class TurnCompletedSignal implements SeatSignal {
  const TurnCompletedSignal({required this.deliveryId, this.stopReason});

  final String deliveryId;
  final String? stopReason;
}

final class TurnCancelledSignal implements SeatSignal {
  const TurnCancelledSignal({required this.deliveryId});

  final String deliveryId;
}

final class TurnFailedSignal implements SeatSignal {
  const TurnFailedSignal({required this.deliveryId, required this.message});

  final String deliveryId;
  final String message;
}

final class TurnWaitingInputSignal implements SeatSignal {
  const TurnWaitingInputSignal({required this.deliveryId});

  final String deliveryId;
}

final class AuthRequiredSignal implements SeatSignal {
  const AuthRequiredSignal({required this.message});

  final String message;
}

final class ConnectionLostSignal implements SeatSignal {
  const ConnectionLostSignal({required this.message});

  final String message;
}

final class SeatClosedSignal implements SeatSignal {
  const SeatClosedSignal();
}

final class InteractionRequestedSignal implements SeatSignal {
  const InteractionRequestedSignal(this.interaction);

  final SeatInteraction interaction;
}

final class InteractionResolvedSignal implements SeatSignal {
  const InteractionResolvedSignal({required this.interactionId, this.response});

  final String interactionId;
  final SeatInteractionResponse? response;
}

final class SeatSubmission {
  const SeatSubmission({required this.deliveryId, required this.text});

  final String deliveryId;
  final String text;
}

enum SeatSubmissionStatus { submitted, unknown, failed }

final class SeatSubmissionResult {
  const SeatSubmissionResult({
    required this.status,
    this.nativeRequestId,
    this.message,
  });

  final SeatSubmissionStatus status;
  final String? nativeRequestId;
  final String? message;
}

final class SeatCancelRequest {
  const SeatCancelRequest({required this.deliveryId});

  final String deliveryId;
}

/// A seat's answer to a requested interaction.
///
/// [payload] carries `{'optionId': String}` when an option was selected.
/// A missing `optionId` (including `{'cancelled': true}`) means cancelled.
final class SeatInteractionResponse {
  const SeatInteractionResponse({
    required this.interactionId,
    required this.payload,
  });

  final String interactionId;
  final Map<String, Object?> payload;
}
