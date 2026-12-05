import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('broadcasts each envelope once to every current subscriber', () async {
    final publisher = BroadcastEventPublisher();
    final first = <EventEnvelope>[];
    final second = <EventEnvelope>[];
    final firstSubscription = publisher.events.listen(first.add);
    final secondSubscription = publisher.events.listen(second.add);
    addTearDown(publisher.close);
    final envelope = _envelope('event-1');

    publisher.publish(envelope);
    await Future<void>.delayed(Duration.zero);

    expect(first, [envelope]);
    expect(second, [envelope]);
    await firstSubscription.cancel();
    await secondSubscription.cancel();
  });

  test('live subscribers do not receive replayed history', () async {
    final publisher = BroadcastEventPublisher();
    addTearDown(publisher.close);
    publisher.publish(_envelope('before-subscribe'));
    final received = <EventEnvelope>[];
    final subscription = publisher.events.listen(received.add);

    await Future<void>.delayed(Duration.zero);
    publisher.publish(_envelope('after-subscribe'));
    await Future<void>.delayed(Duration.zero);

    expect(received.map((event) => event.eventId), ['after-subscribe']);
    await subscription.cancel();
  });

  test('close does not wait for a paused subscriber', () async {
    final publisher = BroadcastEventPublisher();
    final done = Completer<void>();
    final subscription = publisher.events.listen((_) {}, onDone: done.complete)
      ..pause();

    await publisher.close().timeout(const Duration(seconds: 1));
    expect(done.isCompleted, isFalse);
    subscription.resume();
    await done.future;
    await subscription.cancel();
  });

  test(
    'close completes the stream once and rejects later publication',
    () async {
      final publisher = BroadcastEventPublisher();
      final done = Completer<void>();
      final subscription = publisher.events.listen(
        (_) {},
        onDone: done.complete,
      );

      final firstClose = publisher.close();
      final secondClose = publisher.close();
      await firstClose;
      await secondClose;
      await done.future;

      expect(identical(firstClose, secondClose), isTrue);
      expect(() => publisher.publish(_envelope('late')), throwsStateError);
      await subscription.cancel();
    },
  );
}

EventEnvelope _envelope(String eventId) => EventEnvelope(
  eventId: eventId,
  seat: const EventSeatRef(sessionId: 'session', memberId: 'member'),
  agentId: const AgentId('codex'),
  sequence: 1,
  occurredAt: DateTime.utc(2026, 11, 27),
  source: EventSource.runtime,
  payload: const TextDelta('hello'),
);
