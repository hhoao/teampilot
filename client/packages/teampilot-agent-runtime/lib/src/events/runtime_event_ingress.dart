import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;

/// Seat-serialized native-id deduplication and journal-before-publish ingress.
final class RuntimeEventIngress implements contracts.RuntimeEventIngress {
  RuntimeEventIngress({
    required contracts.RuntimeEventJournal journal,
    required contracts.EventPublisher publisher,
    required this.idGenerator,
    required this.clock,
  }) : _journal = journal,
       _publisher = publisher;

  final contracts.RuntimeEventJournal _journal;
  final contracts.EventPublisher _publisher;
  final String Function() idGenerator;
  final DateTime Function() clock;
  final Map<contracts.EventSeatRef, Future<void>> _seatTails = {};
  final Map<
    (contracts.EventSeatRef, contracts.EventSource, String),
    contracts.EventEnvelope
  >
  _nativeEvents = {};
  final Set<contracts.EventSeatRef> _indexedSeats = {};
  Future<void>? _closeFuture;
  bool _closed = false;

  @override
  Future<contracts.EventEnvelope> ingest(contracts.EventDraft draft) {
    if (_closed) {
      return Future<contracts.EventEnvelope>.error(
        StateError('Runtime event ingress is closed'),
      );
    }
    return _serialized(draft.seat, () => _ingest(draft));
  }

  Future<contracts.EventEnvelope> _ingest(contracts.EventDraft draft) async {
    final nativeEventId = draft.nativeEventId;
    if (nativeEventId != null) {
      await _indexSeat(draft.seat);
      final key = (draft.seat, draft.source, nativeEventId);
      final existing = _nativeEvents[key];
      if (existing != null) {
        _assertSameDelivery(existing, draft);
        return existing;
      }
    }

    // Persistence is the visibility boundary. A failed append cannot publish
    // and does not claim the native id, so a later retry remains possible.
    final envelope = await _journal.append(draft);
    if (nativeEventId != null) {
      _nativeEvents[(draft.seat, draft.source, nativeEventId)] = envelope;
    }
    _publisher.publish(envelope);
    return envelope;
  }

  Future<void> _indexSeat(contracts.EventSeatRef seat) async {
    if (_indexedSeats.contains(seat)) return;
    await for (final envelope in _journal.replay(seat)) {
      final nativeEventId = envelope.nativeEventId;
      if (nativeEventId == null) continue;
      _nativeEvents.putIfAbsent((
        envelope.seat,
        envelope.source,
        nativeEventId,
      ), () => envelope);
    }
    // Mark loaded only after replay completes; a failed recovery can be retried.
    _indexedSeats.add(seat);
  }

  void _assertSameDelivery(
    contracts.EventEnvelope existing,
    contracts.EventDraft draft,
  ) {
    if (existing.agentId == draft.agentId &&
        existing.sourceCursor == draft.sourceCursor &&
        existing.payload == draft.payload) {
      return;
    }
    throw StateError(
      'Conflicting native event id for ${draft.seat.sessionId}/'
      '${draft.seat.memberId} from ${draft.source.name}: ${draft.nativeEventId}',
    );
  }

  Future<T> _serialized<T>(
    contracts.EventSeatRef seat,
    Future<T> Function() action,
  ) {
    final previous = _seatTails[seat] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _seatTails[seat] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_seatTails[seat], tail)) _seatTails.remove(seat);
      }),
    );
    return result;
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    // Requests accepted before close may finish their durable append and
    // publish before the shared publisher is torn down.
    await Future.wait(_seatTails.values.toList());
    await _publisher.close();
  }
}
