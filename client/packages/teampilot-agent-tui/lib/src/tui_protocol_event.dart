sealed class TuiProtocolEvent {
  const TuiProtocolEvent();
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
