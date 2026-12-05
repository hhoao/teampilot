import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PromptDeliveryState;

import 'seat_event.dart';
import 'seat_state.dart';

SeatLifecycleState reduceSeatLifecycle(
  SeatLifecycleState state,
  SeatLifecycleEvent event,
) {
  return switch ((state, event)) {
    (SeatLifecycleState.created, SeatStagingStarted()) =>
      SeatLifecycleState.staging,
    (SeatLifecycleState.created, SeatStartRequested()) ||
    (
      SeatLifecycleState.staging,
      SeatStartRequested(),
    ) => SeatLifecycleState.starting,
    (SeatLifecycleState.starting, SeatReady()) => SeatLifecycleState.ready,
    (SeatLifecycleState.created, SeatEnded()) ||
    (SeatLifecycleState.staging, SeatEnded()) ||
    (SeatLifecycleState.starting, SeatEnded()) ||
    (SeatLifecycleState.ready, SeatEnded()) => SeatLifecycleState.ended,
    (SeatLifecycleState.starting, SeatFailed()) ||
    (SeatLifecycleState.ready, SeatFailed()) => SeatLifecycleState.failed,
    (SeatLifecycleState.created, SeatDisposed()) ||
    (SeatLifecycleState.ended, SeatDisposed()) ||
    (SeatLifecycleState.failed, SeatDisposed()) => SeatLifecycleState.disposed,
    _ => throw StateError('Invalid seat lifecycle transition $state + $event'),
  };
}

ConnectionState reduceConnection(ConnectionState state, ConnectionEvent event) {
  return switch ((state, event)) {
    (ConnectionState.idle, ConnectionRequested()) => ConnectionState.connecting,
    (ConnectionState.connecting, ConnectionEstablished()) => ConnectionState.up,
    (ConnectionState.up, ConnectionDegraded()) => ConnectionState.degraded,
    (ConnectionState.degraded, ConnectionRecovered()) => ConnectionState.up,
    (ConnectionState.up, ReconnectRequested()) ||
    (ConnectionState.degraded, ReconnectRequested()) ||
    (ConnectionState.down, ReconnectRequested()) ||
    (
      ConnectionState.failed,
      ReconnectRequested(),
    ) => ConnectionState.reconnecting,
    (ConnectionState.reconnecting, ConnectionEstablished()) =>
      ConnectionState.up,
    (ConnectionState.up, ConnectionDown()) ||
    (ConnectionState.degraded, ConnectionDown()) ||
    (ConnectionState.reconnecting, ConnectionDown()) => ConnectionState.down,
    (ConnectionState.connecting, ConnectionFailed()) ||
    (
      ConnectionState.reconnecting,
      ConnectionFailed(),
    ) => ConnectionState.failed,
    (_, ConnectionClosed()) => ConnectionState.closed,
    _ => throw StateError('Invalid connection transition $state + $event'),
  };
}

TurnState reduceTurn(TurnState state, TurnEvent event) {
  return switch ((state, event)) {
    (TurnState.idle, TurnStarted()) => TurnState.running,
    (TurnState.running, TurnWaitingInput()) => TurnState.waitingInput,
    (TurnState.waitingInput, TurnResumed()) => TurnState.running,
    (TurnState.idle, TurnCancelRequested()) ||
    (TurnState.running, TurnCancelRequested()) ||
    (TurnState.waitingInput, TurnCancelRequested()) => TurnState.cancelling,
    (TurnState.running, TurnCompleted()) ||
    (TurnState.waitingInput, TurnCompleted()) ||
    (TurnState.cancelling, TurnCompleted()) => TurnState.completed,
    // An agent may cancel on its own without a local cancel request, so
    // TurnCancelled is valid from every active turn state.
    (TurnState.running, TurnCancelled()) ||
    (TurnState.waitingInput, TurnCancelled()) ||
    (TurnState.cancelling, TurnCancelled()) => TurnState.cancelled,
    (TurnState.running, TurnFailed()) ||
    (TurnState.waitingInput, TurnFailed()) ||
    (TurnState.cancelling, TurnFailed()) => TurnState.failed,
    (TurnState.completed, TurnReset()) ||
    (TurnState.cancelled, TurnReset()) ||
    (TurnState.failed, TurnReset()) => TurnState.idle,
    _ => throw StateError('Invalid turn transition $state + $event'),
  };
}

PromptDeliveryState reduceDelivery(
  PromptDeliveryState state,
  DeliveryEvent event,
) {
  return switch ((state, event)) {
    (PromptDeliveryState.queued, DeliverySubmitted()) =>
      PromptDeliveryState.submitted,
    (PromptDeliveryState.queued, DeliveryAcknowledged()) =>
      PromptDeliveryState.acknowledged,
    (PromptDeliveryState.submitted, DeliveryAcknowledged()) =>
      PromptDeliveryState.acknowledged,
    (PromptDeliveryState.queued, DeliveryRunning()) ||
    (PromptDeliveryState.submitted, DeliveryRunning()) ||
    (
      PromptDeliveryState.acknowledged,
      DeliveryRunning(),
    ) => PromptDeliveryState.running,
    (PromptDeliveryState.queued, DeliveryCompleted()) ||
    (PromptDeliveryState.submitted, DeliveryCompleted()) ||
    (PromptDeliveryState.acknowledged, DeliveryCompleted()) ||
    (
      PromptDeliveryState.running,
      DeliveryCompleted(),
    ) => PromptDeliveryState.completed,
    (PromptDeliveryState.queued, DeliveryUnknown()) ||
    (PromptDeliveryState.submitted, DeliveryUnknown()) ||
    (PromptDeliveryState.acknowledged, DeliveryUnknown()) ||
    (
      PromptDeliveryState.running,
      DeliveryUnknown(),
    ) => PromptDeliveryState.unknown,
    (PromptDeliveryState.queued, DeliveryFailed()) ||
    (PromptDeliveryState.submitted, DeliveryFailed()) ||
    (PromptDeliveryState.acknowledged, DeliveryFailed()) ||
    (
      PromptDeliveryState.running,
      DeliveryFailed(),
    ) => PromptDeliveryState.failed,
    _ => throw StateError('Invalid delivery transition $state + $event'),
  };
}
