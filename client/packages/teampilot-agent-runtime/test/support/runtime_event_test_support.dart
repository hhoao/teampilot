import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

final class MemoryEventJournal implements RuntimeEventJournal {
  factory MemoryEventJournal({String Function()? eventIdGenerator}) {
    var id = 0;
    return MemoryEventJournal._(eventIdGenerator ?? () => 'event-${++id}');
  }

  MemoryEventJournal._(this._eventIdGenerator);

  final String Function() _eventIdGenerator;
  final Map<EventSeatRef, List<EventEnvelope>> _events = {};
  final Map<EventSeatRef, Future<void>> _tails = {};
  int appendCalls = 0;
  bool failNextAppend = false;
  Completer<EventEnvelope>? appendGate;

  @override
  Future<EventEnvelope> append(EventDraft draft) =>
      _serialized(draft.seat, () => _append(draft));

  Future<EventEnvelope> _append(EventDraft draft) async {
    appendCalls++;
    if (failNextAppend) {
      failNextAppend = false;
      throw StateError('append failed');
    }
    final events = _events.putIfAbsent(draft.seat, () => []);
    final envelope = EventEnvelope(
      eventId: _eventIdGenerator(),
      seat: draft.seat,
      agentId: draft.agentId,
      sequence: events.length + 1,
      occurredAt: draft.occurredAt.toUtc(),
      source: draft.source,
      sourceCursor: draft.sourceCursor,
      nativeEventId: draft.nativeEventId,
      payload: draft.payload,
    );
    events.add(envelope);
    final gate = appendGate;
    return gate == null ? envelope : await gate.future;
  }

  @override
  Stream<EventEnvelope> replay(
    EventSeatRef seat, {
    int afterSequence = 0,
  }) async* {
    for (final envelope in _events[seat] ?? const <EventEnvelope>[]) {
      if (envelope.sequence > afterSequence) yield envelope;
    }
  }

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async =>
      _events.keys.where((seat) => seat.sessionId == sessionId).toList();

  Future<T> _serialized<T>(EventSeatRef seat, Future<T> Function() action) {
    final previous = _tails[seat] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _tails[seat] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[seat], tail)) _tails.remove(seat);
      }),
    );
    return result;
  }
}

final class RuntimeEventHarness {
  RuntimeEventHarness({MemoryEventJournal? journal, DateTime Function()? clock})
    : journal = journal ?? MemoryEventJournal(),
      clock = clock ?? _defaultClock {
    publisher = BroadcastEventPublisher();
    subscription = publisher.events.listen(published.add);
    ingress = RuntimeEventIngress(
      journal: this.journal,
      publisher: publisher,
      idGenerator: _defaultId,
      clock: this.clock,
    );
  }

  final MemoryEventJournal journal;
  final DateTime Function() clock;
  late final BroadcastEventPublisher publisher;
  late final RuntimeEventIngress ingress;
  late final StreamSubscription<EventEnvelope> subscription;
  final List<EventEnvelope> published = [];

  Future<void> close() async {
    await ingress.close();
    await subscription.cancel();
  }
}

final class TestRuntimeProjection implements RuntimeProjection {
  @override
  RuntimeProjectionState state = RuntimeProjectionState();

  @override
  void update(RuntimeProjectionState state) => this.state = state;
}

final class SilentRuntimeLogger implements AgentRuntimeLogger {
  final errors = <String>[];

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {
    errors.add(message);
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

EventEnvelope testEnvelope(
  EventSeatRef seat,
  int sequence,
  AgentEvent payload, {
  EventSource source = EventSource.runtime,
  String? nativeEventId,
}) => EventEnvelope(
  eventId: 'event-$sequence',
  seat: seat,
  agentId: const AgentId('fake'),
  sequence: sequence,
  occurredAt: DateTime.utc(2026, 11, 27),
  source: source,
  nativeEventId: nativeEventId,
  payload: payload,
);

String _defaultId() => 'event-${DateTime.now().microsecondsSinceEpoch}';
DateTime _defaultClock() => DateTime.utc(2026, 11, 27);
