import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test('replay and live delivery produce the same projection', () async {
    final events = [
      testEnvelope(_seat, 1, const contracts.SessionStarted()),
      testEnvelope(_seat, 2, const contracts.TurnStarted(deliveryId: 'd1')),
      testEnvelope(_seat, 3, const contracts.TextDelta('hello')),
    ];
    final replayJournal = MemoryEventJournal();
    final liveJournal = MemoryEventJournal();
    for (final event in events) {
      await replayJournal.append(_draft(event));
    }
    final replay = _Harness(replayJournal);
    final live = _Harness(liveJournal);
    await replay.runner.attach(_seat);
    await live.runner.attach(_seat);
    for (final event in events) {
      live.publisher.publish(event);
    }
    await Future<void>.delayed(Duration.zero);

    expect(replay.runner.state, live.runner.state);
    expect(replay.projection.state, live.projection.state);
    expect(replay.runner.state.sequence, 3);
    expect(replay.runner.state.turn, TurnState.running);
    await replay.close();
    await live.close();
  });

  test(
    'subscribes before replay and merges an event published during replay',
    () async {
      final journal = _GatedReplayJournal();
      final first = testEnvelope(_seat, 1, const contracts.SessionStarted());
      final second = testEnvelope(
        _seat,
        2,
        const contracts.TurnStarted(deliveryId: 'during-replay'),
      );
      journal.events.add(first);
      final publisher = BroadcastEventPublisher();
      final projection = TestRuntimeProjection();
      final runner = ProjectionRunner(
        journal: journal,
        publisher: publisher,
        projection: projection,
        initialState: RuntimeProjectionState(),
      );
      final attaching = runner.attach(_seat);
      await journal.paused.future;

      // This event is live-only from the replay stream's perspective.
      journal.events.add(second);
      publisher.publish(second);
      journal.release.complete();
      await attaching;

      expect(runner.state.sequence, 2);
      expect(runner.state.activeDeliveryId, 'during-replay');
      expect(projection.state, runner.state);
      await runner.close();
      await publisher.close();
    },
  );

  test('duplicate and out-of-order live envelopes are ignored', () async {
    final harness = _Harness(MemoryEventJournal());
    await harness.runner.attach(_seat);
    final states = <RuntimeProjectionState>[];
    final subscription = harness.runner.states.listen(states.add);
    final third = testEnvelope(
      _seat,
      3,
      const contracts.TurnStarted(deliveryId: 'd3'),
    );
    final second = testEnvelope(
      _seat,
      2,
      const contracts.TurnStarted(deliveryId: 'd2'),
    );

    harness.publisher.publish(third);
    harness.publisher.publish(second);
    harness.publisher.publish(third);
    await Future<void>.delayed(Duration.zero);

    expect(harness.runner.state.sequence, 3);
    expect(harness.runner.state.activeDeliveryId, 'd3');
    expect(states, hasLength(1));
    await subscription.cancel();
    await harness.close();
  });

  test('events for another seat do not advance the projection', () async {
    final harness = _Harness(MemoryEventJournal());
    await harness.runner.attach(_seat);
    const other = EventSeatRef(sessionId: 's', memberId: 'other');

    harness.publisher.publish(
      testEnvelope(other, 1, const contracts.SessionStarted()),
    );
    await Future<void>.delayed(Duration.zero);

    expect(harness.runner.state.sequence, 0);
    await harness.close();
  });

  test('detach stops live updates and close is idempotent', () async {
    final harness = _Harness(MemoryEventJournal());
    await harness.runner.attach(_seat);
    harness.publisher.publish(
      testEnvelope(_seat, 1, const contracts.SessionStarted()),
    );
    await Future<void>.delayed(Duration.zero);
    await harness.runner.detach();
    harness.publisher.publish(
      testEnvelope(_seat, 2, const contracts.SessionEnded()),
    );
    await Future<void>.delayed(Duration.zero);

    expect(harness.runner.state.sequence, 1);
    expect(harness.runner.state.sessionEnded, isFalse);
    final done = harness.runner.states.drain();
    final closing = harness.runner.close();
    expect(harness.runner.close(), same(closing));
    await closing;
    await done;
    await harness.publisher.close();
  });

  test('close does not wait for a paused state subscriber', () async {
    final harness = _Harness(MemoryEventJournal());
    await harness.runner.attach(_seat);
    final subscription = harness.runner.states.listen((_) {})..pause();

    await harness.runner.close().timeout(const Duration(seconds: 1));
    subscription.resume();
    await subscription.cancel();
    await harness.publisher.close();
  });

  test('attach is idempotent and rejects a second seat', () async {
    final harness = _Harness(MemoryEventJournal());
    await harness.runner.attach(_seat);
    await harness.runner.attach(_seat);

    await expectLater(
      harness.runner.attach(
        const EventSeatRef(sessionId: 's', memberId: 'other'),
      ),
      throwsStateError,
    );
    await harness.close();
  });

  test('replay resumes after the supplied initial sequence', () async {
    final journal = MemoryEventJournal();
    await journal.append(
      _draft(testEnvelope(_seat, 1, const contracts.SessionStarted())),
    );
    await journal.append(
      _draft(testEnvelope(_seat, 2, const contracts.SessionEnded())),
    );
    final publisher = BroadcastEventPublisher();
    final projection = TestRuntimeProjection();
    final runner = ProjectionRunner(
      journal: journal,
      publisher: publisher,
      projection: projection,
      initialState: RuntimeProjectionState(sequence: 1, sessionStarted: true),
    );

    await runner.attach(_seat);
    expect(runner.state.sequence, 2);
    expect(runner.state.sessionStarted, isTrue);
    expect(runner.state.sessionEnded, isTrue);
    await runner.close();
    await publisher.close();
  });
}

final _seat = EventSeatRef(sessionId: 's', memberId: 'm');

EventDraft _draft(EventEnvelope event) => EventDraft(
  seat: event.seat,
  agentId: event.agentId,
  source: event.source,
  sourceCursor: event.sourceCursor,
  occurredAt: event.occurredAt,
  nativeEventId: event.nativeEventId,
  payload: event.payload,
);

final class _Harness {
  _Harness(this.journal);

  final MemoryEventJournal journal;
  late final publisher = BroadcastEventPublisher();
  late final projection = TestRuntimeProjection();
  late final runner = ProjectionRunner(
    journal: journal,
    publisher: publisher,
    projection: projection,
    initialState: RuntimeProjectionState(),
  );

  Future<void> close() async {
    await runner.close();
    await publisher.close();
  }
}

final class _GatedReplayJournal implements RuntimeEventJournal {
  final events = <EventEnvelope>[];
  final paused = Completer<void>();
  final release = Completer<void>();

  @override
  Future<EventEnvelope> append(EventDraft draft) async {
    final event = testEnvelope(
      draft.seat,
      events.where((event) => event.seat == draft.seat).length + 1,
      draft.payload,
      source: draft.source,
      nativeEventId: draft.nativeEventId,
    );
    events.add(event);
    return event;
  }

  @override
  Stream<EventEnvelope> replay(
    EventSeatRef seat, {
    int afterSequence = 0,
  }) async* {
    final snapshot = List<EventEnvelope>.of(events);
    for (final event in snapshot) {
      if (event.seat == seat && event.sequence > afterSequence) {
        yield event;
      }
    }
    paused.complete();
    await release.future;
  }

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async => events
      .map((event) => event.seat)
      .where((seat) => seat.sessionId == sessionId)
      .toSet()
      .toList();
}
