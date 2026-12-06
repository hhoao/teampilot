import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'tui_activity_tracker.dart';
import 'tui_automation.dart';
import 'tui_bracketed_paste_writer.dart';
import 'tui_delivery_outcome.dart';
import 'tui_event_decoder.dart';
import 'tui_input_readiness.dart';
import 'tui_protocol_config.dart';
import 'tui_protocol_event.dart';
import 'tui_screen_probe.dart';
import 'tui_submission_machine.dart';
import 'tui_surface.dart';

final class TuiSeatChannel implements SeatChannel {
  TuiSeatChannel({
    required ByteChannel byteChannel,
    required TuiSurface surface,
    required Stream<TuiProtocolEvent> protocolEvents,
    required TuiEventDecoder eventDecoder,
    required TuiProtocolConfig config,
    DateTime Function()? now,
  }) : _byteChannel = byteChannel,
       _surface = surface,
       _eventDecoder = eventDecoder,
       _config = config {
    if (config.readinessPollInterval <= Duration.zero) {
      throw ArgumentError.value(
        config.readinessPollInterval,
        'config.readinessPollInterval',
        'must be greater than zero',
      );
    }
    if (config.bootGateNudgeGap <= Duration.zero) {
      throw ArgumentError.value(
        config.bootGateNudgeGap,
        'config.bootGateNudgeGap',
        'must be greater than zero',
      );
    }
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: _onListen,
      onCancel: _onCancel,
    );
    _eventsController = StreamController<SeatContentEvent>.broadcast(
      onListen: _onEventsListen,
      onCancel: _onEventsCancel,
    );
    _writer = TuiBracketedPasteWriter(byteChannel);
    _surfaceWatch = TuiInputSurfaceWatch(now: now);
    _activity = TuiActivityTracker(
      idleAfter: config.idleAfter,
      bootQuietAfter: config.bootQuietAfter,
      bootMaxWait: config.bootMaxWait,
      now: now,
      onBootFrameChanged: (_) {
        unawaited(_evaluateReadiness());
      },
    );
    _inputSubscription = byteChannel.input.listen(
      (bytes) {
        unawaited(_onBytes(bytes));
      },
      onError: (Object error, StackTrace stackTrace) =>
          _transportFailed(error, stackTrace),
    );
    _eventSubscription = protocolEvents.listen(
      _onProtocolEvent,
      onError: (Object error, StackTrace stackTrace) =>
          _transportFailed(error, stackTrace),
    );
    unawaited(
      byteChannel.exitCode.then(
        (_) => _onExit(),
        onError: (Object error, StackTrace stackTrace) =>
            _transportFailed(error, stackTrace),
      ),
    );
    _readinessTimer = Timer.periodic(config.readinessPollInterval, (_) {
      unawaited(_evaluateReadiness());
    });
  }

  final ByteChannel _byteChannel;
  final TuiSurface _surface;
  final TuiEventDecoder _eventDecoder;
  final TuiProtocolConfig _config;
  late final StreamController<SeatSignal> _controller;
  late final StreamController<SeatContentEvent> _eventsController;
  late final TuiBracketedPasteWriter _writer;
  late final TuiInputSurfaceWatch _surfaceWatch;
  late final TuiActivityTracker _activity;
  late final StreamSubscription<Uint8List> _inputSubscription;
  late final StreamSubscription<TuiProtocolEvent> _eventSubscription;
  Timer? _readinessTimer;

  final _pending = Queue<SeatSubmission>();
  final _readinessWaiters =
      <
        String,
        ({SeatSubmission submission, Completer<SeatSubmissionResult> result})
      >{};
  final _pendingSignals = <SeatSignal>[];
  final _pendingEvents = <SeatContentEvent>[];
  int _nextContentCursor = 0;
  bool _hasEventListener = false;
  int _eventListenerCount = 0;
  bool _isReady = false;
  bool _closed = false;
  bool _aborted = false;
  bool _exitReported = false;
  bool _hasListener = false;
  int _listenerCount = 0;
  bool _draining = false;
  Future<void>? _drainFuture;
  String _lastProbeWindow = '';
  DateTime? _lastBootGateNudgeAt;
  SeatSubmission? _active;
  bool _accepted = false;
  bool _cancelRequested = false;

  // Uncorrelated late content stays fenced until the next delivery is acknowledged.
  bool _discardContentAfterCancel = false;

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  @override
  Stream<SeatContentEvent> get events => _eventsController.stream;

  bool get isReady => _isReady;

  int get pendingSubmissionCount => _readinessWaiters.length + _pending.length;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    if (_closed || _aborted) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'TUI seat is closed',
      );
    }
    if (!_isReady) {
      final existing = _readinessWaiters[submission.deliveryId];
      if (existing != null) {
        if (existing.submission.text != submission.text) {
          throw StateError(
            'delivery ${submission.deliveryId} already has different text',
          );
        }
        return existing.result.future;
      }
      final waiter = (
        submission: submission,
        result: Completer<SeatSubmissionResult>(),
      );
      _readinessWaiters[submission.deliveryId] = waiter;
      return waiter.result.future;
    }
    _pending.add(submission);
    _scheduleDrain();
    return const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    final waiter = _readinessWaiters.remove(request.deliveryId);
    if (waiter != null) {
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          SeatSubmissionResult(
            status: SeatSubmissionStatus.failed,
            message: 'TUI submission was cancelled before readiness',
          ),
        );
      }
      return;
    }
    var removedQueued = false;
    _pending.removeWhere((submission) {
      if (submission.deliveryId != request.deliveryId) return false;
      removedQueued = true;
      return true;
    });
    if (removedQueued) {
      _emit(TurnCancelledSignal(deliveryId: request.deliveryId));
      _scheduleDrain();
      return;
    }
    if (!_matches(request.deliveryId)) return;
    _cancelRequested = true;
    await _writer.writeInterrupt(
      _config.interruptPlan,
      canExecute: () => !_closed && !_aborted,
    );
    if (_matches(request.deliveryId)) {
      _finishActive(TurnCancelledSignal(deliveryId: request.deliveryId));
    }
  }

  @override
  Future<void> respond(SeatInteractionResponse response) {
    throw UnsupportedError(
      'TUI interaction decoding is not part of the Plan 5A driver: '
      '${response.interactionId}',
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _aborted = true;
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    _pending.clear();
    _active = null;
    _failReadinessWaiters('TUI seat closed before readiness');
    await _inputSubscription.cancel();
    await _eventSubscription.cancel();
    await _byteChannel.close();
    final drain = _drainFuture;
    if (drain != null) await drain;
    _pendingEvents.clear();
    unawaited(_eventsController.close());
    unawaited(_controller.close());
  }

  void _scheduleDrain() {
    if (_closed || _aborted || _draining || _drainFuture != null) return;
    if (_active != null || _pending.isEmpty) return;
    final future = _drain();
    _drainFuture = future.whenComplete(() {
      _drainFuture = null;
    });
    unawaited(_drainFuture!);
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (!_closed && !_aborted && _active == null && _pending.isNotEmpty) {
        final submission = _pending.removeFirst();
        _active = submission;
        _accepted = false;
        _cancelRequested = false;
        _activity.latchTurnQuietBaseline();
        final machine = TuiSubmission(budget: _submissionBudget)..begin();
        final automation = TuiAutomation(
          surface: _surface,
          writer: _writer,
          config: _config,
          isAcked: () => _accepted,
          isAborted: () =>
              _aborted || _cancelRequested || !_matches(submission.deliveryId),
        );
        try {
          final outcome = await automation.continueSubmission(
            machine,
            submission.text,
          );
          if (!_matches(submission.deliveryId)) continue;
          if (_cancelRequested) {
            _finishActive(
              TurnCancelledSignal(deliveryId: submission.deliveryId),
            );
            continue;
          }
          if (_accepted) continue;
          switch (outcome) {
            case TuiDeliveryOutcome.submitted:
              _acceptActive();
            case TuiDeliveryOutcome.pasteNotFound:
            case TuiDeliveryOutcome.crStuck:
              _finishActive(
                TurnFailedSignal(
                  deliveryId: submission.deliveryId,
                  message: 'TUI submission was not confirmed: $outcome',
                ),
              );
            case TuiDeliveryOutcome.aborted:
              _finishActive(
                TurnFailedSignal(
                  deliveryId: submission.deliveryId,
                  message: 'TUI submission was aborted',
                ),
              );
          }
        } on Object catch (error, stackTrace) {
          _transportFailed(error, stackTrace);
          return;
        }
      }
    } finally {
      _draining = false;
      if (!_closed && !_aborted && _active == null && _pending.isNotEmpty) {
        _scheduleDrain();
      }
    }
  }

  TuiSubmissionBudget get _submissionBudget => TuiSubmissionBudget(
    stagingMaxAttempts: _config.timing.stagingMaxAttempts,
    stagingRetryInterval: _config.timing.stagingRetryInterval,
    sendMaxCrAttempts: _config.timing.crMaxAttempts,
    sendAckTimeout: _config.timing.sendAckTimeout,
  );

  Future<void> _onBytes(Uint8List bytes) async {
    if (_closed || _aborted) return;
    try {
      _activity.notePtyBytes(bytes);
      _surface.feed(bytes);
      await _surface.sync();
      await _evaluateReadiness();
    } on Object catch (error, stackTrace) {
      _transportFailed(error, stackTrace);
    }
  }

  Future<void> _evaluateReadiness() async {
    if (_closed || _aborted || _isReady) return;
    try {
      await _surface.sync();
      if (_closed || _aborted || _isReady) return;
      final probeWindow = describeTuiProbeWindow(
        _surface.grid,
        scanRows: _probeScanRows,
      );
      _lastProbeWindow = probeWindow;
      if (_config.readiness.needsBootGateNudge(probeWindow)) {
        _maybeNudgeBootGate();
        return;
      }
      if (!_activity.isBootFrameReady) return;
      if (!_surfaceWatch.observe(
        readiness: _config.readiness,
        probeWindow: probeWindow,
      )) {
        return;
      }
      _isReady = true;
      _readinessTimer?.cancel();
      _readinessTimer = null;
      _promoteReadinessWaiters();
      _emit(const SeatReadySignal());
    } on Object catch (error, stackTrace) {
      _transportFailed(error, stackTrace);
    }
  }

  int get _probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  void _maybeNudgeBootGate() {
    final now = DateTime.now();
    final last = _lastBootGateNudgeAt;
    if (last != null && now.difference(last) < _config.bootGateNudgeGap) return;
    _lastBootGateNudgeAt = now;
    unawaited(
      _writer.submitCr(
        canExecute: () =>
            !_closed &&
            !_aborted &&
            !_isReady &&
            _config.readiness.needsBootGateNudge(_lastProbeWindow),
      ),
    );
  }

  void _promoteReadinessWaiters() {
    final waiters = List.of(_readinessWaiters.values);
    _readinessWaiters.clear();
    for (final waiter in waiters) {
      _pending.add(waiter.submission);
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          const SeatSubmissionResult(status: SeatSubmissionStatus.submitted),
        );
      }
    }
    _scheduleDrain();
  }

  void _failReadinessWaiters(String message) {
    final waiters = List.of(_readinessWaiters.values);
    _readinessWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.result.isCompleted) {
        waiter.result.complete(
          SeatSubmissionResult(
            status: SeatSubmissionStatus.failed,
            message: message,
          ),
        );
      }
    }
  }

  void _onProtocolEvent(TuiProtocolEvent event) {
    if (_closed || _aborted) return;
    switch (event) {
      case TuiContentObserved():
        _onContentObserved(event);
      case TuiHookAcknowledged():
        if (_matches(event.deliveryId)) _acceptActive();
      case TuiIdleObserved():
        final active = _active;
        if (active == null ||
            (event.deliveryId != null &&
                event.deliveryId != active.deliveryId)) {
          return;
        }
        if (_accepted) {
          _finishActive(TurnCompletedSignal(deliveryId: active.deliveryId));
        } else if (_config.crAckConfig.hookSubmitAck) {
          _finishActive(
            TurnFailedSignal(
              deliveryId: active.deliveryId,
              message: 'TUI went idle without the authoritative submit hook',
            ),
          );
        } else {
          _acceptActive();
          _finishActive(TurnCompletedSignal(deliveryId: active.deliveryId));
        }
      case TuiTurnCancelled():
        final cancelled = _active;
        if (cancelled == null ||
            (event.deliveryId != null &&
                event.deliveryId != cancelled.deliveryId)) {
          return;
        }
        _finishActive(TurnCancelledSignal(deliveryId: cancelled.deliveryId));
      case TuiProcessExited():
        _onExit();
    }
  }

  void _onContentObserved(TuiContentObserved observation) {
    if (_discardContentAfterCancel) return;
    final deliveryId = observation.deliveryId;
    if (deliveryId != null && deliveryId != _active?.deliveryId) return;
    for (final event in _eventDecoder.decode(observation)) {
      final nativeEventId = event.nativeEventId ?? observation.nativeEventId;
      _emitEvent(
        SeatContentEvent(
          payload: event.payload,
          sourceCursor:
              event.sourceCursor ??
              observation.sourceCursor ??
              (nativeEventId != null
                  ? EventCursor(source: EventSource.tui, value: nativeEventId)
                  : EventCursor(
                      source: EventSource.tui,
                      value: 'tui-${++_nextContentCursor}',
                    )),
          nativeEventId: nativeEventId,
          occurredAt: event.occurredAt ?? observation.occurredAt,
        ),
      );
    }
  }

  void _acceptActive() {
    final active = _active;
    if (active == null || _accepted) return;
    _accepted = true;
    _discardContentAfterCancel = false;
    _emit(PromptAcknowledgedSignal(deliveryId: active.deliveryId));
    _emit(TurnStartedSignal(deliveryId: active.deliveryId));
  }

  void _finishActive(SeatSignal signal) {
    final active = _active;
    if (active == null) return;
    if (signal is TurnCancelledSignal) _discardContentAfterCancel = true;
    _active = null;
    _accepted = false;
    _cancelRequested = false;
    _emit(signal);
    _scheduleDrain();
  }

  void _onExit() {
    if (_closed || _exitReported) return;
    _exitReported = true;
    _aborted = true;
    _pending.clear();
    _failReadinessWaiters('TUI process exited before readiness');
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    _emit(const SeatClosedSignal());
  }

  void _transportFailed(Object error, StackTrace stackTrace) {
    if (_closed || _aborted) return;
    _aborted = true;
    _pending.clear();
    _failReadinessWaiters('TUI transport failed before readiness');
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _activity.disposePresencePush();
    _emit(ConnectionLostSignal(message: 'TUI transport failed: $error'));
    final active = _active;
    if (active != null) {
      _finishActive(
        TurnFailedSignal(
          deliveryId: active.deliveryId,
          message: 'TUI transport failed: $error',
        ),
      );
    }
  }

  bool _matches(String? deliveryId) {
    final active = _active;
    return active != null &&
        (deliveryId == null || deliveryId == active.deliveryId);
  }

  void _emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_hasListener) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  void _emitEvent(SeatContentEvent event) {
    if (_eventsController.isClosed) return;
    if (_hasEventListener) {
      _eventsController.add(event);
    } else {
      _pendingEvents.add(event);
    }
  }

  void _onEventsListen() {
    _eventListenerCount++;
    _hasEventListener = true;
    final pending = List<SeatContentEvent>.of(_pendingEvents);
    _pendingEvents.clear();
    for (final event in pending) {
      if (!_eventsController.isClosed) _eventsController.add(event);
    }
  }

  void _onEventsCancel() {
    _eventListenerCount--;
    if (_eventListenerCount == 0) _hasEventListener = false;
  }

  void _onListen() {
    _listenerCount++;
    _hasListener = true;
    final pending = List<SeatSignal>.of(_pendingSignals);
    _pendingSignals.clear();
    for (final signal in pending) {
      if (!_controller.isClosed) _controller.add(signal);
    }
  }

  void _onCancel() {
    _listenerCount--;
    if (_listenerCount == 0) _hasListener = false;
  }
}
