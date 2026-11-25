enum SeatLifecycleState {
  created,
  staging,
  starting,
  ready,
  ended,
  failed,
  disposed,
}

enum ConnectionState {
  idle,
  connecting,
  up,
  degraded,
  reconnecting,
  down,
  failed,
  closed,
}

enum TurnState {
  idle,
  running,
  waitingInput,
  cancelling,
  completed,
  cancelled,
  failed,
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
