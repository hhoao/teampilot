part of 'seat_runtime.dart';

extension _SeatRuntimeSignals on SeatRuntime {
  void _onSignal(SeatSignal signal, int generation) {
    if (generation != _generation || _disposed || _isTerminalLifecycle) return;
    var changed = false;
    switch (signal) {
      case SeatReadySignal():
        if (_lifecycle != SeatLifecycleState.ready) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatReady());
          changed = true;
        }
        if (_connection != ConnectionState.up) {
          _connection = reduceConnection(_connection, ConnectionEstablished());
          changed = true;
        }
        if (_turn == TurnState.completed ||
            _turn == TurnState.cancelled ||
            _turn == TurnState.failed) {
          _turn = reduceTurn(_turn, TurnReset());
          changed = true;
        }
        if (signal.nativeSessionId != null) {
          _binding = _binding.copyWith(
            nativeSession: NativeSessionHandle(signal.nativeSessionId!),
          );
        }
        _error = null;
        changed = true;
      case PromptAcknowledgedSignal():
        changed = _advanceDelivery(
          signal.deliveryId,
          DeliveryAcknowledged(),
          nativeRequestId: signal.nativeRequestId,
        );
      case TurnStartedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        changed = _advanceDelivery(signal.deliveryId, DeliveryRunning());
        if (_turn == TurnState.idle) {
          _turn = reduceTurn(_turn, TurnStarted());
          changed = true;
        }
      case TurnCompletedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        changed = _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnCompleted());
          changed = true;
        }
        changed = _clearPendingInteraction() || changed;
      case TurnCancelledSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        changed = _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnCancelled());
          changed = true;
        }
        changed = _clearPendingInteraction() || changed;
      case TurnFailedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        changed = _advanceDelivery(
          signal.deliveryId,
          DeliveryFailed(),
          message: signal.message,
        );
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnFailed());
          changed = true;
        }
        _error = signal.message;
        changed = true;
        changed = _clearPendingInteraction() || changed;
      case TurnWaitingInputSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        if (_turn == TurnState.running) {
          _turn = reduceTurn(_turn, TurnWaitingInput());
          changed = true;
        }
      case InteractionRequestedSignal():
        _pendingInteraction = signal.interaction;
        changed = true;
      case InteractionResolvedSignal():
        if (_pendingInteraction?.id == signal.interactionId) {
          _pendingInteraction = null;
          changed = true;
        }
      case AuthRequiredSignal():
        if (!_recovering) {
          _recovering = true;
          unawaited(_recoverAuth(signal.message));
        }
      case ConnectionLostSignal():
        if (_pendingInteraction != null) {
          _pendingInteraction = null;
          changed = true;
        }
        if (_connection == ConnectionState.up ||
            _connection == ConnectionState.degraded ||
            _connection == ConnectionState.reconnecting) {
          _connection = reduceConnection(_connection, ConnectionDown());
          _error = signal.message;
          changed = true;
          unawaited(reconnect());
        }
      case SeatClosedSignal():
        _pendingInteraction = null;
        if (!_isTerminalLifecycle) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          if (_connection != ConnectionState.closed) {
            _connection = reduceConnection(_connection, ConnectionClosed());
          }
          _failActiveDeliveries();
          changed = true;
        }
    }
    if (changed) _publish();
  }
}
