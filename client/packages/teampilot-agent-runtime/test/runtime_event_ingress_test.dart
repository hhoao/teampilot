import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('publishes only after a successful durable append', () async {
    final journal = _FakeJournal();
    final publisher = BroadcastEventPublisher();
    final published = <EventEnvelope>[];
    final subscription = publisher.events.listen(published.add);
    final runtimeIngress = _runtimeIngress(journal, publisher);
    journal.appendGate = Completer<EventEnvelope>();
    const seat = EventSeatRef(sessionId: 'session', memberId: 'member');

    final pending = runtimeIngress.ingest(_draft(seat));
    await journal.appendStarted.future;
    expect(journal.appendCalls, 1);
    expect(published, isEmpty);
    final durable = journal.events.single;
    journal.appendGate!.complete(durable);

    expect(await pending, durable);
    await Future<void>.delayed(Duration.zero);
    expect(published, [durable]);
    await runtimeIngress.close();
    await subscription.cancel();
  });

  test(
    'same native delivery returns the stored envelope without republishing',
    () async {
      final harness = _RealHarness();
      final firstDraft = _draft(harness.seat);

      final first = await harness.runtimeIngress.ingest(firstDraft);
      final duplicate = await harness.runtimeIngress.ingest(
        _draft(harness.seat, occurredAt: DateTime.utc(2027)),
      );

      expect(duplicate, same(first));
      expect(await harness.journal.replay(harness.seat).toList(), [first]);
      expect(harness.published, [first]);
      await harness.close();
    },
  );

  test(
    'conflicting agent, cursor, or payload for a native id fails closed',
    () async {
      final harness = _RealHarness();
      final first = await harness.runtimeIngress.ingest(_draft(harness.seat));
      final conflicts = [
        _draft(harness.seat, agentId: const AgentId('other')),
        _draft(
          harness.seat,
          cursor: const EventCursor(
            source: EventSource.acp,
            value: 'different',
          ),
        ),
        _draft(harness.seat, payload: const TextDelta('different')),
      ];

      for (final conflict in conflicts) {
        await expectLater(
          harness.runtimeIngress.ingest(conflict),
          throwsStateError,
        );
      }
      expect(await harness.journal.replay(harness.seat).toList(), [first]);
      expect(harness.published, [first]);
      await harness.close();
    },
  );

  test('native id identity includes seat and source', () async {
    final harness = _RealHarness();
    const otherSeat = EventSeatRef(sessionId: 'session', memberId: 'other');

    final first = await harness.runtimeIngress.ingest(_draft(harness.seat));
    final otherSource = await harness.runtimeIngress.ingest(
      _draft(harness.seat, source: EventSource.hook),
    );
    final otherSeatEvent = await harness.runtimeIngress.ingest(
      _draft(otherSeat),
    );

    expect(
      [first.sequence, otherSource.sequence, otherSeatEvent.sequence],
      [1, 2, 1],
    );
    await Future<void>.delayed(Duration.zero);
    expect(harness.published, [first, otherSource, otherSeatEvent]);
    await harness.close();
  });

  test('cold ingress rebuilds native id index from replay', () async {
    final storage = MemoryEventStorage();
    final firstHarness = _RealHarness(storage: storage);
    final first = await firstHarness.runtimeIngress.ingest(
      _draft(firstHarness.seat),
    );
    await firstHarness.close();

    final restarted = _RealHarness(storage: storage);
    final duplicate = await restarted.runtimeIngress.ingest(
      _draft(restarted.seat),
    );

    expect(duplicate, first);
    expect(restarted.published, isEmpty);
    expect(await restarted.journal.replay(restarted.seat).toList(), [first]);
    await expectLater(
      restarted.runtimeIngress.ingest(
        _draft(restarted.seat, payload: const TextDelta('conflict')),
      ),
      throwsStateError,
    );
    await restarted.close();
  });

  test(
    'concurrent duplicate deliveries append and publish exactly once',
    () async {
      final harness = _RealHarness();

      final results = await Future.wait([
        for (var index = 0; index < 20; index++)
          harness.runtimeIngress.ingest(_draft(harness.seat)),
      ]);

      expect(results.every((event) => event == results.first), isTrue);
      expect(await harness.journal.replay(harness.seat).toList(), [
        results.first,
      ]);
      expect(harness.published, [results.first]);
      await harness.close();
    },
  );

  test('append failure does not publish or claim the native id', () async {
    final journal = _FakeJournal()..failNextAppend = true;
    final publisher = BroadcastEventPublisher();
    final published = <EventEnvelope>[];
    final subscription = publisher.events.listen(published.add);
    final runtimeIngress = _runtimeIngress(journal, publisher);

    await expectLater(runtimeIngress.ingest(_draft(_seat)), throwsStateError);
    expect(published, isEmpty);
    final accepted = await runtimeIngress.ingest(_draft(_seat));
    final duplicate = await runtimeIngress.ingest(_draft(_seat));

    expect(duplicate, accepted);
    expect(journal.appendCalls, 2);
    expect(published, [accepted]);
    await runtimeIngress.close();
    await subscription.cancel();
  });

  test('events without native ids are not deduplicated', () async {
    final harness = _RealHarness();

    final first = await harness.runtimeIngress.ingest(
      _draft(harness.seat, nativeId: null),
    );
    final second = await harness.runtimeIngress.ingest(
      _draft(harness.seat, nativeId: null),
    );

    expect([first.sequence, second.sequence], [1, 2]);
    await Future<void>.delayed(Duration.zero);
    expect(harness.published, [first, second]);
    await harness.close();
  });

  test(
    'close drains accepted work, closes publisher, and rejects new requests',
    () async {
      final journal = _FakeJournal();
      final publisher = BroadcastEventPublisher();
      final published = <EventEnvelope>[];
      final subscription = publisher.events.listen(published.add);
      final runtimeIngress = _runtimeIngress(journal, publisher);
      journal.appendGate = Completer<EventEnvelope>();

      final pending = runtimeIngress.ingest(_draft(_seat));
      await journal.appendStarted.future;
      final closing = runtimeIngress.close();
      await expectLater(runtimeIngress.ingest(_draft(_seat)), throwsStateError);
      journal.appendGate!.complete(journal.events.single);
      final accepted = await pending;
      await closing;
      await runtimeIngress.close();

      expect(published, [accepted]);
      expect(() => publisher.publish(accepted), throwsStateError);
      await subscription.cancel();
    },
  );
}

const _seat = EventSeatRef(sessionId: 'session', memberId: 'member');

RuntimeEventIngress _runtimeIngress(
  RuntimeEventJournal journal,
  EventPublisher publisher,
) => RuntimeEventIngress(
  journal: journal,
  publisher: publisher,
  idGenerator: () => 'unused-by-journal-contract',
  clock: () => DateTime.utc(2026, 11, 27),
);

EventDraft _draft(
  EventSeatRef seat, {
  AgentId agentId = const AgentId('codex'),
  EventSource source = EventSource.acp,
  EventCursor? cursor,
  String? nativeId = 'native-1',
  AgentEvent payload = const TextDelta('hello'),
  DateTime? occurredAt,
}) => EventDraft(
  seat: seat,
  agentId: agentId,
  source: source,
  sourceCursor: cursor,
  occurredAt: occurredAt ?? DateTime.utc(2026, 11, 27),
  nativeEventId: nativeId,
  payload: payload,
);

final class _RealHarness {
  _RealHarness({EventStorage? storage})
    : storage = storage ?? MemoryEventStorage(),
      seat = _seat {
    journal = JsonlEventJournal(
      journalRoot: '/runtime/events',
      storage: this.storage,
      eventIdGenerator: _idGenerator,
      clock: () => DateTime.utc(2026, 11, 27),
    );
    publisher = BroadcastEventPublisher();
    subscription = publisher.events.listen(published.add);
    runtimeIngress = RuntimeEventIngress(
      journal: journal,
      publisher: publisher,
      idGenerator: _idGenerator,
      clock: () => DateTime.utc(2026, 11, 27),
    );
  }

  final EventStorage storage;
  final EventSeatRef seat;
  late final JsonlEventJournal journal;
  late final BroadcastEventPublisher publisher;
  late final RuntimeEventIngress runtimeIngress;
  late final StreamSubscription<EventEnvelope> subscription;
  final published = <EventEnvelope>[];

  Future<void> close() async {
    await runtimeIngress.close();
    await subscription.cancel();
  }
}

String _idGenerator() => 'event-${DateTime.now().microsecondsSinceEpoch}';

final class _FakeJournal implements RuntimeEventJournal {
  final events = <EventEnvelope>[];
  final appendStarted = Completer<void>();
  int appendCalls = 0;
  bool failNextAppend = false;
  Completer<EventEnvelope>? appendGate;

  @override
  Future<EventEnvelope> append(EventDraft draft) async {
    appendCalls++;
    if (!appendStarted.isCompleted) appendStarted.complete();
    if (failNextAppend) {
      failNextAppend = false;
      throw StateError('append failed');
    }
    final envelope = EventEnvelope(
      eventId: 'event-${events.length + 1}',
      seat: draft.seat,
      agentId: draft.agentId,
      sequence: events.length + 1,
      occurredAt: draft.occurredAt,
      source: draft.source,
      sourceCursor: draft.sourceCursor,
      nativeEventId: draft.nativeEventId,
      payload: draft.payload,
    );
    events.add(envelope);
    return appendGate == null ? envelope : await appendGate!.future;
  }

  @override
  Stream<EventEnvelope> replay(
    EventSeatRef seat, {
    int afterSequence = 0,
  }) async* {
    for (final event in events) {
      if (event.seat == seat && event.sequence > afterSequence) yield event;
    }
  }

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async => events
      .map((event) => event.seat)
      .where((seat) => seat.sessionId == sessionId)
      .toSet()
      .toList();
}
