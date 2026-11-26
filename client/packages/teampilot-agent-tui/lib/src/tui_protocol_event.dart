import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

sealed class TuiProtocolEvent {
  const TuiProtocolEvent();
}

/// A native structured content observation, separate from terminal bytes.
///
/// [payload] is an unparsed hook-shaped object at this boundary. Adapters must
/// populate [sourceCursor], [nativeEventId], and [occurredAt] when the native
/// source provides them. The seat channel uses [nativeEventId] as the cursor
/// when no explicit cursor exists, or assigns a local monotonic cursor.
///
/// A non-null [deliveryId] correlates content with its originating delivery so
/// the seat channel can reject stale observations after cancellation.
final class TuiContentObserved extends TuiProtocolEvent {
  const TuiContentObserved({
    required this.payload,
    this.deliveryId,
    this.sourceCursor,
    this.nativeEventId,
    this.occurredAt,
  });

  final Map<String, Object?> payload;
  final String? deliveryId;
  final EventCursor? sourceCursor;
  final String? nativeEventId;
  final DateTime? occurredAt;
}

/// Authoritative native submit-hook observation for the active delivery.
/// A non-null [deliveryId] lets the host reject stale hook observations.
final class TuiHookAcknowledged extends TuiProtocolEvent {
  const TuiHookAcknowledged({this.deliveryId, this.nativeEventId});

  final String? deliveryId;
  final String? nativeEventId;
}

/// Host-observed end of active TUI work after the input surface went quiet.
final class TuiIdleObserved extends TuiProtocolEvent {
  const TuiIdleObserved({this.deliveryId});

  final String? deliveryId;
}

/// Native cancellation observation, distinct from a local cancel request.
final class TuiTurnCancelled extends TuiProtocolEvent {
  const TuiTurnCancelled({this.deliveryId});

  final String? deliveryId;
}

/// Process exit observation. ByteChannel.exitCode remains the transport authority.
final class TuiProcessExited extends TuiProtocolEvent {
  const TuiProcessExited({this.exitCode});

  final int? exitCode;
}
