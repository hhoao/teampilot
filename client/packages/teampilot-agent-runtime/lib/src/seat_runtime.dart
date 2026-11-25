import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'seat_event.dart';
import 'seat_reducer.dart';
import 'seat_ref.dart';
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

  /// Generation observed at the last explicit close, so reconnect can detect
  /// a close that landed while it was tearing down the old channel without
  /// mistaking a concurrent reconnect's channel generation for a close.
  int _closeGeneration = 0;
  String? _error;
  SeatInteraction? _pendingInteraction;
  bool _disposed = false;
  bool _recovering = false;
  Completer<void>? _disposeCompleter;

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
    pendingInteraction: _pendingInteraction,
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
      _markConnectionFailed(error);
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<PromptReceipt> submitPrompt(PromptRequest request) async {
    _assertReady();
    if (request.seat != _seat) {
      throw ArgumentError.value(request.seat, 'seat', 'does not match runtime');
    }
    final rawKey = request.idempotencyKey;
    final key = rawKey.trim().isEmpty ? _idGenerator() : rawKey.trim();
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
    if ((!_isTurnCancellable() && !_isPreTurnDeliveryActive()) ||
        receipt.state.isTerminal ||
        _activeDelivery?.deliveryId != receipt.deliveryId) {
      return;
    }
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
    if (_disposed || _isTerminalLifecycle) return;
    final closeGeneration = _closeGeneration;
    if (_connection != ConnectionState.reconnecting &&
        (_connection == ConnectionState.up ||
            _connection == ConnectionState.degraded ||
            _connection == ConnectionState.down ||
            _connection == ConnectionState.failed)) {
      _connection = reduceConnection(_connection, ReconnectRequested());
    }
    _publish();
    await _closeChannelSafely('seat reconnect');
    // close()/dispose() may have landed while the old channel was closing.
    if (_disposed ||
        _isTerminalLifecycle ||
        closeGeneration != _closeGeneration) {
      return;
    }
    try {
      await _openChannel();
    } on Object catch (error) {
      if (_disposed || _isTerminalLifecycle) return;
      _markConnectionFailed(error);
    }
  }

  Future<void> close() async {
    if (_disposed || _lifecycle == SeatLifecycleState.disposed) return;
    _generation++;
    _closeGeneration = _generation;
    if (!_isTerminalLifecycle) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
    }
    if (_connection != ConnectionState.closed) {
      _connection = reduceConnection(_connection, ConnectionClosed());
    }
    Object? closeError;
    StackTrace? closeStackTrace;
    try {
      await _closeChannel();
    } on Object catch (error, stackTrace) {
      closeError = error;
      closeStackTrace = stackTrace;
    }
    _pendingInteraction = null;
    _failActiveDeliveries();
    _publish();
    if (closeError != null) {
      Error.throwWithStackTrace(
        closeError,
        closeStackTrace ?? StackTrace.empty,
      );
    }
  }

  Future<void> dispose() {
    final pending = _disposeCompleter;
    if (pending != null) return pending.future;
    if (_disposed) return Future<void>.value();
    final completer = Completer<void>();
    _disposeCompleter = completer;
    unawaited(_runDispose(completer));
    return completer.future;
  }

  Future<void> _runDispose(Completer<void> completer) async {
    try {
      await close();
    } on Object catch (error, stackTrace) {
      logger.error(
        'seat dispose failed to close channel',
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      _finalizeDispose();
      if (!_snapshots.isClosed) await _snapshots.close();
      if (!completer.isCompleted) completer.complete();
    } on Object catch (error, stackTrace) {
      if (!completer.isCompleted) completer.completeError(error, stackTrace);
    }
  }

  void _finalizeDispose() {
    if (_lifecycle == SeatLifecycleState.created ||
        _lifecycle == SeatLifecycleState.ended ||
        _lifecycle == SeatLifecycleState.failed) {
      _lifecycle = reduceSeatLifecycle(_lifecycle, SeatDisposed());
    } else if (_lifecycle == SeatLifecycleState.staging ||
        _lifecycle == SeatLifecycleState.starting ||
        _lifecycle == SeatLifecycleState.ready) {
      _lifecycle = reduceSeatLifecycle(
        reduceSeatLifecycle(_lifecycle, SeatEnded()),
        SeatDisposed(),
      );
    }
    _disposed = true;
    _pendingInteraction = null;
    _failActiveDeliveries();
    _publish();
  }

  Future<void> _openChannel() async {
    // Never install a channel on a seat that ended while we were preparing it.
    if (_disposed || _isTerminalLifecycle) return;
    final generation = ++_generation;
    final channel = await connector.connect(_binding);
    if (_disposed || _isTerminalLifecycle || generation != _generation) {
      try {
        await channel.close();
      } on Object catch (error, stackTrace) {
        logger.error(
          'stale seat channel close failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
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

  bool get _isTerminalLifecycle =>
      _lifecycle == SeatLifecycleState.ended ||
      _lifecycle == SeatLifecycleState.failed ||
      _lifecycle == SeatLifecycleState.disposed;

  bool _isTurnActive() =>
      _turn == TurnState.running ||
      _turn == TurnState.waitingInput ||
      _turn == TurnState.cancelling;

  bool _isTurnCancellable() =>
      _turn == TurnState.running || _turn == TurnState.waitingInput;

  bool _isPreTurnDeliveryActive() {
    final state = _activeDelivery?.state;
    return _turn == TurnState.idle &&
        (state == PromptDeliveryState.submitted ||
            state == PromptDeliveryState.acknowledged);
  }

  /// Terminal turn signals are a defensive backstop: drivers are expected to
  /// emit InteractionResolvedSignal, but a stale pending interaction must
  /// never survive the turn that owned it.
  bool _clearPendingInteraction() {
    if (_pendingInteraction == null) return false;
    _pendingInteraction = null;
    return true;
  }

  bool _isActiveDelivery(String deliveryId) {
    final active = _activeDelivery;
    return active != null &&
        active.deliveryId == deliveryId &&
        !active.state.isTerminal;
  }

  bool _advanceDelivery(
    String deliveryId,
    DeliveryEvent event, {
    String? nativeRequestId,
    String? message,
  }) {
    final current = _receipts[deliveryId];
    if (current == null || current.state.isTerminal) return false;
    final next = _tryReduceDelivery(current.state, event);
    if (next == null) return false;
    _setDelivery(
      PromptReceipt(
        deliveryId: deliveryId,
        state: next,
        nativeRequestId: nativeRequestId ?? current.nativeRequestId,
        message: message ?? current.message,
      ),
    );
    return true;
  }

  /// Reducers stay strict; duplicate or out-of-order signals simply don't
  /// advance the delivery and must never throw out of a stream callback.
  PromptDeliveryState? _tryReduceDelivery(
    PromptDeliveryState state,
    DeliveryEvent event,
  ) {
    try {
      return reduceDelivery(state, event);
    } on StateError {
      return null;
    }
  }

  void _setDelivery(PromptReceipt receipt) {
    _receipts[receipt.deliveryId] = receipt;
    final active = _activeDelivery;
    if (active == null ||
        active.deliveryId == receipt.deliveryId ||
        active.state.isTerminal) {
      _activeDelivery = receipt;
    }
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
    final generation = _generation;
    _pendingInteraction = null;
    try {
      if (_disposed || _isTerminalLifecycle) return;
      if (_connection == ConnectionState.up ||
          _connection == ConnectionState.degraded ||
          _connection == ConnectionState.down ||
          _connection == ConnectionState.failed) {
        _connection = reduceConnection(_connection, ReconnectRequested());
      }
      _error = reason;
      _publish();
      final outcome = await recovery.recover(
        binding: _binding,
        seatKey: '${_seat.sessionId}/${_seat.memberId}',
        reason: reason,
      );
      // A close/dispose (or a newer generation) may have landed while the
      // recovery handler was pending; its result must be discarded.
      if (_disposed || generation != _generation || _isTerminalLifecycle) {
        return;
      }
      switch (outcome) {
        case SeatRecoveryOutcome.recovered:
          await reconnect();
        case SeatRecoveryOutcome.needsUserAction:
          if (!_isTerminalLifecycle) {
            _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          }
          if (_connection != ConnectionState.closed) {
            _connection = reduceConnection(_connection, ConnectionClosed());
          }
          await _closeChannelSafely('auth recovery close');
          _failActiveDeliveries();
          _publish();
        case SeatRecoveryOutcome.failed:
          if (_lifecycle == SeatLifecycleState.starting ||
              _lifecycle == SeatLifecycleState.ready) {
            _lifecycle = reduceSeatLifecycle(_lifecycle, SeatFailed());
          } else if (!_isTerminalLifecycle) {
            _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          }
          if (_connection == ConnectionState.connecting ||
              _connection == ConnectionState.reconnecting) {
            _connection = reduceConnection(_connection, ConnectionFailed());
          }
          await _closeChannelSafely('auth recovery close');
          _failActiveDeliveries();
          _publish();
      }
    } finally {
      _recovering = false;
    }
  }

  void _markConnectionFailed(Object error) {
    if (_connection == ConnectionState.connecting ||
        _connection == ConnectionState.reconnecting) {
      _connection = reduceConnection(_connection, ConnectionFailed());
    }
    _error = error.toString();
    _failActiveDeliveries();
    _publish();
  }

  Future<void> _closeChannelSafely(String context) async {
    try {
      await _closeChannel();
    } on Object catch (error, stackTrace) {
      logger.error(
        '$context: failed to close seat channel',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _closeChannel() async {
    final subscription = _subscription;
    final channel = _channel;
    _subscription = null;
    _channel = null;
    await subscription?.cancel();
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
