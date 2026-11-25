import 'package:equatable/equatable.dart';

import 'seat_ref.dart';
import 'seat_state.dart';

final class PromptRequest {
  const PromptRequest({
    required this.seat,
    required this.text,
    required this.idempotencyKey,
  });

  final SeatRef seat;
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
