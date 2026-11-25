import 'package:equatable/equatable.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class PromptRequest {
  const PromptRequest({
    required this.seat,
    required this.text,
    required this.idempotencyKey,
  });

  final RuntimeSeatKey seat;
  final String text;
  final String idempotencyKey;
}

final class PromptReceipt extends Equatable {
  const PromptReceipt({
    required this.deliveryId,
    required this.state,
    this.nativeRequestId,
    this.message,
  });

  final String deliveryId;
  final PromptDeliveryState state;
  final String? nativeRequestId;
  final String? message;

  @override
  List<Object?> get props => [deliveryId, state, nativeRequestId, message];
}

enum PromptDeliveryState {
  queued,
  submitted,
  acknowledged,
  running,
  completed,
  unknown,
  failed,
}

extension PromptDeliveryStateX on PromptDeliveryState {
  bool get isTerminal =>
      this == PromptDeliveryState.completed ||
      this == PromptDeliveryState.unknown ||
      this == PromptDeliveryState.failed;
}
