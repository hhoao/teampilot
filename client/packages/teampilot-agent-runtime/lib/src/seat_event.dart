sealed class SeatLifecycleEvent {}

final class SeatStagingStarted implements SeatLifecycleEvent {
  const SeatStagingStarted();
}

final class SeatStartRequested implements SeatLifecycleEvent {
  const SeatStartRequested();
}

final class SeatReady implements SeatLifecycleEvent {
  const SeatReady();
}

final class SeatEnded implements SeatLifecycleEvent {
  const SeatEnded();
}

final class SeatFailed implements SeatLifecycleEvent {
  const SeatFailed();
}

final class SeatDisposed implements SeatLifecycleEvent {
  const SeatDisposed();
}

sealed class ConnectionEvent {}

final class ConnectionRequested implements ConnectionEvent {
  const ConnectionRequested();
}

final class ConnectionEstablished implements ConnectionEvent {
  const ConnectionEstablished();
}

final class ConnectionDegraded implements ConnectionEvent {
  const ConnectionDegraded();
}

final class ConnectionRecovered implements ConnectionEvent {
  const ConnectionRecovered();
}

final class ReconnectRequested implements ConnectionEvent {
  const ReconnectRequested();
}

final class ConnectionDown implements ConnectionEvent {
  const ConnectionDown();
}

final class ConnectionFailed implements ConnectionEvent {
  const ConnectionFailed();
}

final class ConnectionClosed implements ConnectionEvent {
  const ConnectionClosed();
}

sealed class TurnEvent {}

final class TurnStarted implements TurnEvent {
  const TurnStarted();
}

final class TurnWaitingInput implements TurnEvent {
  const TurnWaitingInput();
}

final class TurnResumed implements TurnEvent {
  const TurnResumed();
}

final class TurnCancelRequested implements TurnEvent {
  const TurnCancelRequested();
}

final class TurnCompleted implements TurnEvent {
  const TurnCompleted();
}

final class TurnCancelled implements TurnEvent {
  const TurnCancelled();
}

final class TurnFailed implements TurnEvent {
  const TurnFailed();
}

final class TurnReset implements TurnEvent {
  const TurnReset();
}

sealed class DeliveryEvent {}

final class DeliverySubmitted implements DeliveryEvent {
  const DeliverySubmitted();
}

final class DeliveryAcknowledged implements DeliveryEvent {
  const DeliveryAcknowledged();
}

final class DeliveryRunning implements DeliveryEvent {
  const DeliveryRunning();
}

final class DeliveryCompleted implements DeliveryEvent {
  const DeliveryCompleted();
}

final class DeliveryUnknown implements DeliveryEvent {
  const DeliveryUnknown();
}

final class DeliveryFailed implements DeliveryEvent {
  const DeliveryFailed();
}
