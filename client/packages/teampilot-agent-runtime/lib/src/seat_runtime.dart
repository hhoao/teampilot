import 'dart:async';

import 'prompt.dart';
import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_event.dart';
import 'seat_reducer.dart';
import 'seat_ref.dart';
import 'seat_signal.dart';
import 'seat_snapshot.dart';
import 'seat_state.dart';

final class SeatRuntime {
  SeatRuntime({
    required SeatBinding binding,
    required SeatRef seat,
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _binding = binding,
       _seat = seat,
       _idGenerator = idGenerator;

  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final String Function() _idGenerator;

  final SeatRef _seat;
  final _snapshots = StreamController<SeatSnapshot>.broadcast();
  final _receipts = <String, PromptReceipt>{};
  final _promptTexts = <String, String>{};
  final _deliveryCompleters = <String, Completer<PromptReceipt>>{};
  final Map<SeatRef, Future<void>> _tails = {};

  SeatBinding _binding;
  SeatChannel? _channel;
  StreamSubscription<SeatSignal>? _subscription;
  SeatLifecycleState _lifecycle = SeatLifecycleState.created;
  ConnectionState _connection = ConnectionState.idle;
  TurnState _turn = TurnState.idle;
  PromptReceipt? _activeDelivery;
  int _generation = 0;
  String? _error;
  bool _disposed = false;

  Stream<SeatSnapshot> get snapshots => _snapshots.stream;

  SeatSnapshot get snapshot => SeatSnapshot(
    seat: _seat,
    binding: _binding,
    lifecycle: _lifecycle,
    connection: _connection,
    turn: _turn,
    activeDelivery: _activeDelivery,
    generation: _generation,
    error: _error,
  );

  Future<void> start() async {
    _assertNotTerminal();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatStagingStarted());
    _publish();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatStartRequested());
    _connection = reduceConnection(_connection, ConnectionRequested());
    _publish();

    try {
      await _openChannel();
    } on Object catch (error, stackTrace) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatFailed());
      _connection = reduceConnection(_connection, ConnectionFailed());
      _error = error.toString();
      _failActiveDeliveries();
      _publish();
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<PromptReceipt> submitPrompt(PromptRequest request) async {
    _assertReady();
    if (request.seat != _seat) {
      throw ArgumentError.value(request.seat, 'seat', 'does not match runtime');
    }
    final key = request.idempotencyKey.trim().isEmpty
        ? _idGenerator()
        : request.idempotencyKey;
    final existing = _deliveryCompleters[key];
    if (existing != null) {
      if (_promptTexts[key] != request.text) {
        throw StateError('idempotency key $key already has different text');
      }
      return existing.future;
    }

    if (_turn == TurnState.completed ||
        _turn == TurnState.cancelled ||
        _turn == TurnState.failed) {
      _turn = reduceTurn(_turn, TurnReset());
    }

    final completer = Completer<PromptReceipt>();
    _deliveryCompleters[key] = completer;
    _promptTexts[key] = request.text;
    _setDelivery(
      PromptReceipt(deliveryId: key, state: PromptDeliveryState.queued),
    );

    final previous = _tails[_seat] ?? Future<void>.value();
    final done = previous.then((_) => _submit(key, request.text, completer));
    _tails[_seat] = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  Future<PromptReceipt> _submit(
    String deliveryId,
    String text,
    Completer<PromptReceipt> completer,
  ) async {
    try {
      final channel = _channel;
      if (channel == null) throw StateError('seat channel is not open');
      final result = await channel.submit(
        SeatSubmission(deliveryId: deliveryId, text: text),
      );
      final event = switch (result.status) {
        SeatSubmissionStatus.submitted => DeliverySubmitted(),
        SeatSubmissionStatus.unknown => DeliveryUnknown(),
        SeatSubmissionStatus.failed => DeliveryFailed(),
      };
      _advanceDelivery(
        deliveryId,
        event,
        nativeRequestId: result.nativeRequestId,
        message: result.message,
      );
      _publish();
    } on Object catch (error) {
      _advanceDelivery(deliveryId, DeliveryFailed(), message: error.toString());
      _publish();
    }
    return completer.future;
  }

  Future<void> cancel(PromptReceipt receipt) async {
    _assertReady();
    if (receipt.state.isTerminal) return;
    final channel = _channel;
    if (channel == null) throw StateError('seat channel is not open');
    _turn = reduceTurn(_turn, TurnCancelRequested());
    _publish();
    await channel.cancel(SeatCancelRequest(deliveryId: receipt.deliveryId));
  }

  Future<void> respond(SeatInteractionResponse response) async {
    _assertReady();
    final channel = _channel;
    if (channel == null) throw StateError('seat channel is not open');
    await channel.respond(response);
  }

  Future<void> reconnect() async {
    if (_disposed ||
        _lifecycle == SeatLifecycleState.ended ||
        _lifecycle == SeatLifecycleState.failed) {
      return;
    }
    if (_connection != ConnectionState.reconnecting) {
      _connection = reduceConnection(_connection, ReconnectRequested());
    }
    _publish();
    await _closeChannel();
    try {
      await _openChannel();
    } on Object catch (error) {
      _connection = reduceConnection(_connection, ConnectionFailed());
      _error = error.toString();
      _failActiveDeliveries();
      _publish();
    }
  }

  Future<void> close() async {
    if (_disposed || _lifecycle == SeatLifecycleState.disposed) return;
    _generation++;
    if (_lifecycle == SeatLifecycleState.created ||
        _lifecycle == SeatLifecycleState.staging ||
        _lifecycle == SeatLifecycleState.starting ||
        _lifecycle == SeatLifecycleState.ready) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
    }
    if (_connection != ConnectionState.closed) {
      _connection = reduceConnection(_connection, ConnectionClosed());
    }
    await _closeChannel();
    _failActiveDeliveries();
    _publish();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await close();
    _lifecycle = reduceSeatLifecycle(_lifecycle, SeatDisposed());
    _disposed = true;
    _publish();
    await _snapshots.close();
  }

  Future<void> _openChannel() async {
    final generation = ++_generation;
    final channel = await connector.connect(_binding);
    if (_disposed || generation != _generation) {
      await channel.close();
      return;
    }
    _channel = channel;
    _subscription = channel.signals.listen(
      (signal) => _onSignal(signal, generation),
      onError: (Object error, StackTrace stackTrace) {
        if (generation != _generation) return;
        logger.error(
          'seat channel error',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
  }

  void _onSignal(SeatSignal signal, int generation) {
    if (generation != _generation || _disposed) return;
    switch (signal) {
      case SeatReadySignal():
        if (_lifecycle != SeatLifecycleState.ready) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatReady());
        }
        if (_connection != ConnectionState.up) {
          _connection = reduceConnection(_connection, ConnectionEstablished());
        }
        if (_turn == TurnState.completed ||
            _turn == TurnState.cancelled ||
            _turn == TurnState.failed) {
          _turn = reduceTurn(_turn, TurnReset());
        }
        _binding = _binding.copyWith(nativeSession: signal.nativeSession);
        _error = null;
        _publish();
      case PromptAcknowledgedSignal():
        _advanceDelivery(
          signal.deliveryId,
          DeliveryAcknowledged(),
          nativeRequestId: signal.nativeRequestId,
        );
        _publish();
      case TurnStartedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryRunning());
        if (_turn == TurnState.idle) {
          _turn = reduceTurn(_turn, TurnStarted());
        }
        _publish();
      case TurnCompletedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnCompleted());
        }
        _publish();
      case TurnCancelledSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(signal.deliveryId, DeliveryCompleted());
        if (_turn == TurnState.cancelling) {
          _turn = reduceTurn(_turn, TurnCancelled());
        }
        _publish();
      case TurnFailedSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        _advanceDelivery(
          signal.deliveryId,
          DeliveryFailed(),
          message: signal.message,
        );
        if (_isTurnActive()) {
          _turn = reduceTurn(_turn, TurnFailed());
        }
        _error = signal.message;
        _publish();
      case TurnWaitingInputSignal():
        if (!_receipts.containsKey(signal.deliveryId)) return;
        if (_turn == TurnState.running) {
          _turn = reduceTurn(_turn, TurnWaitingInput());
        }
        _publish();
      case AuthRequiredSignal():
        unawaited(_recoverAuth(signal.message));
      case ConnectionLostSignal():
        _connection = reduceConnection(_connection, ConnectionDown());
        _error = signal.message;
        _publish();
        unawaited(reconnect());
      case SeatClosedSignal():
        if (_lifecycle != SeatLifecycleState.ended &&
            _lifecycle != SeatLifecycleState.failed) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          _connection = reduceConnection(_connection, ConnectionClosed());
          _failActiveDeliveries();
          _publish();
        }
    }
  }

  bool _isTurnActive() =>
      _turn == TurnState.running ||
      _turn == TurnState.waitingInput ||
      _turn == TurnState.cancelling;

  void _advanceDelivery(
    String deliveryId,
    DeliveryEvent event, {
    String? nativeRequestId,
    String? message,
  }) {
    final current = _receipts[deliveryId];
    if (current == null || current.state.isTerminal) return;
    _setDelivery(
      PromptReceipt(
        deliveryId: deliveryId,
        state: reduceDelivery(current.state, event),
        nativeRequestId: nativeRequestId ?? current.nativeRequestId,
        message: message ?? current.message,
      ),
    );
  }

  void _setDelivery(PromptReceipt receipt) {
    _receipts[receipt.deliveryId] = receipt;
    _activeDelivery = receipt;
    if (receipt.state.isTerminal) {
      final completer = _deliveryCompleters[receipt.deliveryId];
      if (completer != null && !completer.isCompleted) {
        completer.complete(receipt);
      }
    }
  }

  void _failActiveDeliveries() {
    for (final receipt in _receipts.values) {
      if (receipt.state.isTerminal) continue;
      final event = receipt.state == PromptDeliveryState.queued
          ? DeliveryFailed()
          : DeliveryUnknown();
      _setDelivery(
        PromptReceipt(
          deliveryId: receipt.deliveryId,
          state: reduceDelivery(receipt.state, event),
          nativeRequestId: receipt.nativeRequestId,
          message: 'seat closed before delivery completed',
        ),
      );
    }
  }

  Future<void> _recoverAuth(String reason) async {
    _connection = reduceConnection(_connection, ReconnectRequested());
    _error = reason;
    _publish();
    final outcome = await recovery.recover(
      binding: _binding,
      seatKey: '${_seat.sessionId}/${_seat.memberId}',
      reason: reason,
    );
    switch (outcome) {
      case SeatRecoveryOutcome.recovered:
        await reconnect();
      case SeatRecoveryOutcome.needsUserAction:
        _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
        _connection = reduceConnection(_connection, ConnectionClosed());
        await _closeChannel();
        _failActiveDeliveries();
        _publish();
      case SeatRecoveryOutcome.failed:
        _lifecycle = reduceSeatLifecycle(_lifecycle, SeatFailed());
        _connection = reduceConnection(_connection, ConnectionFailed());
        await _closeChannel();
        _failActiveDeliveries();
        _publish();
    }
  }

  Future<void> _closeChannel() async {
    await _subscription?.cancel();
    _subscription = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) await channel.close();
  }

  void _assertNotTerminal() {
    if (_disposed ||
        _lifecycle == SeatLifecycleState.ended ||
        _lifecycle == SeatLifecycleState.failed ||
        _lifecycle == SeatLifecycleState.disposed) {
      throw StateError('seat runtime is terminal: $_lifecycle');
    }
  }

  void _assertReady() {
    if (_lifecycle != SeatLifecycleState.ready ||
        (_connection != ConnectionState.up &&
            _connection != ConnectionState.degraded)) {
      throw StateError('seat runtime is not ready: $_lifecycle/$_connection');
    }
  }

  void _publish() {
    if (!_snapshots.isClosed) _snapshots.add(snapshot);
  }
}

extension _SeatBindingCopy on SeatBinding {
  SeatBinding copyWith({NativeSessionHandle? nativeSession}) => SeatBinding(
    agentId: agentId,
    environment: environment,
    workTarget: workTarget,
    protocol: protocol,
    transport: transport,
    launchPlanDigest: launchPlanDigest,
    securityPolicy: securityPolicy,
    nativeSession: nativeSession ?? this.nativeSession,
  );
}
