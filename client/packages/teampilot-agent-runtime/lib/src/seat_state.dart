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
