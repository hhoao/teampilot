import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'runtime_projection.dart';

/// Replays one seat, then merges the live events observed during replay.
final class ProjectionRunner {
  ProjectionRunner({
    required RuntimeEventJournal journal,
    required EventPublisher publisher,
    required RuntimeProjection projection,
    required RuntimeProjectionState initialState,
  }) : _journal = journal,
       _publisher = publisher,
       _projection = projection,
       _state = initialState {
    _states.add(initialState);
  }

  final RuntimeEventJournal _journal;
  final EventPublisher _publisher;
  final RuntimeProjection _projection;
  final _states = StreamController<RuntimeProjectionState>.broadcast();
  final List<EventEnvelope> _buffered = [];
  RuntimeProjectionState _state;
  EventSeatRef? _seat;
  StreamSubscription<EventEnvelope>? _subscription;
  int _attachmentVersion = 0;
  bool _buffering = false;
  bool _closed = false;
  Future<void>? _closeFuture;

  RuntimeProjectionState get state => _state;
  Stream<RuntimeProjectionState> get states => _states.stream;

  Future<void> attach(EventSeatRef seat) async {
    if (_closed) throw StateError('projection runner is closed');
    final attached = _seat;
    if (attached == seat) return;
    if (attached != null) {
      throw StateError('projection runner is already attached to $attached');
    }

    final version = ++_attachmentVersion;
    _seat = seat;
    _buffering = true;
    _buffered.clear();
    // Subscribe before touching replay. Anything published from this point on
    // is retained until the durable snapshot has been reduced.
    final subscription = _publisher.events.listen(
      (envelope) {
        if (version != _attachmentVersion || envelope.seat != seat) return;
        if (_buffering) {
          _buffered.add(envelope);
        } else {
          _apply(envelope);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (version == _attachmentVersion && !_closed) {
          _states.addError(error, stackTrace);
        }
      },
    );
    _subscription = subscription;

    try {
      await for (final envelope in _journal.replay(
        seat,
        afterSequence: _state.sequence,
      )) {
        if (version != _attachmentVersion || envelope.seat != seat) continue;
        _apply(envelope);
      }
      if (version != _attachmentVersion || _closed) return;
      while (_buffered.isNotEmpty) {
        _buffered.sort((a, b) => a.sequence.compareTo(b.sequence));
        final batch = List<EventEnvelope>.of(_buffered);
        _buffered.clear();
        for (final envelope in batch) {
          if (version != _attachmentVersion || _closed) return;
          _apply(envelope);
        }
      }
    } on Object {
      if (version == _attachmentVersion) {
        _seat = null;
        _subscription = null;
        _buffered.clear();
        await subscription.cancel();
      }
      rethrow;
    } finally {
      if (version == _attachmentVersion) _buffering = false;
    }
  }

  Future<void> detach() async {
    if (_seat == null && _subscription == null) return;
    _attachmentVersion++;
    _seat = null;
    _buffering = false;
    _buffered.clear();
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    await detach();
    unawaited(_states.close());
  }

  void _apply(EventEnvelope envelope) {
    final next = RuntimeProjection.reduce(_state, envelope);
    if (identical(next, _state)) return;
    _state = next;
    _projection.update(next);
    if (!_states.isClosed) _states.add(next);
  }
}
