import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PromptDeliveryState;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('seat lifecycle follows staging start ready ended disposed', () {
    var state = SeatLifecycleState.created;
    state = reduceSeatLifecycle(state, SeatStagingStarted());
    expect(state, SeatLifecycleState.staging);
    state = reduceSeatLifecycle(state, SeatStartRequested());
    expect(state, SeatLifecycleState.starting);
    state = reduceSeatLifecycle(state, SeatReady());
    expect(state, SeatLifecycleState.ready);
    state = reduceSeatLifecycle(state, SeatEnded());
    expect(state, SeatLifecycleState.ended);
    state = reduceSeatLifecycle(state, SeatDisposed());
    expect(state, SeatLifecycleState.disposed);
  });

  test('connection reconnect ignores late ready from old generation', () {
    var state = ConnectionState.idle;
    state = reduceConnection(state, ConnectionRequested());
    expect(state, ConnectionState.connecting);
    state = reduceConnection(state, ConnectionEstablished());
    expect(state, ConnectionState.up);
    state = reduceConnection(state, ReconnectRequested());
    expect(state, ConnectionState.reconnecting);
    state = reduceConnection(state, ConnectionEstablished());
    expect(state, ConnectionState.up);
  });

  test('connection retries from failed after reconnect requested', () {
    expect(
      reduceConnection(ConnectionState.failed, ReconnectRequested()),
      ConnectionState.reconnecting,
    );
  });

  test('turn supports waiting input and cancellation', () {
    var state = TurnState.idle;
    state = reduceTurn(state, TurnStarted());
    expect(state, TurnState.running);
    state = reduceTurn(state, TurnWaitingInput());
    expect(state, TurnState.waitingInput);
    state = reduceTurn(state, TurnResumed());
    expect(state, TurnState.running);
    state = reduceTurn(state, TurnCancelRequested());
    expect(state, TurnState.cancelling);
    state = reduceTurn(state, TurnCancelled());
    expect(state, TurnState.cancelled);
    state = reduceTurn(state, TurnReset());
    expect(state, TurnState.idle);
  });

  test('idle turn accepts a local cancel before delivery starts', () {
    expect(
      reduceTurn(TurnState.idle, TurnCancelRequested()),
      TurnState.cancelling,
    );
  });

  test(
    'agent-initiated cancellation is valid from every active turn state',
    () {
      expect(
        reduceTurn(TurnState.running, TurnCancelled()),
        TurnState.cancelled,
      );
      expect(
        reduceTurn(TurnState.waitingInput, TurnCancelled()),
        TurnState.cancelled,
      );
      expect(
        reduceTurn(TurnState.cancelling, TurnCancelled()),
        TurnState.cancelled,
      );
    },
  );

  test('turn completes normally from running and waitingInput', () {
    var running = reduceTurn(TurnState.idle, TurnStarted());
    expect(running, TurnState.running);
    expect(reduceTurn(running, TurnCompleted()), TurnState.completed);

    var waiting = reduceTurn(running, TurnWaitingInput());
    expect(waiting, TurnState.waitingInput);
    expect(reduceTurn(waiting, TurnCompleted()), TurnState.completed);
  });

  test('delivery separates submitted acknowledged running and completed', () {
    var state = PromptDeliveryState.queued;
    state = reduceDelivery(state, DeliverySubmitted());
    expect(state, PromptDeliveryState.submitted);
    state = reduceDelivery(state, DeliveryAcknowledged());
    expect(state, PromptDeliveryState.acknowledged);
    state = reduceDelivery(state, DeliveryRunning());
    expect(state, PromptDeliveryState.running);
    state = reduceDelivery(state, DeliveryCompleted());
    expect(state, PromptDeliveryState.completed);
  });

  test('illegal transition throws StateError', () {
    expect(
      () => reduceSeatLifecycle(
        SeatLifecycleState.disposed,
        SeatStartRequested(),
      ),
      throwsStateError,
    );
    expect(() => reduceTurn(TurnState.idle, TurnCompleted()), throwsStateError);
  });
}
