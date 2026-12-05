import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test(
    'permission and question events expose requests and correlate replies',
    () async {
      final publisher = BroadcastEventPublisher();
      final dispatcher = InteractionDispatcher(publisher: publisher);
      final requests = <InteractionRequest>[];
      final subscription = dispatcher.requests.listen(requests.add);
      final permission = _interaction(
        'permission',
        contracts.SeatInteractionKind.permission,
      );
      final question = _interaction(
        'question',
        contracts.SeatInteractionKind.question,
      );
      final permissionResponse = dispatcher.pending(_seat, permission.id);
      final questionResponse = dispatcher.pending(_seat, question.id);
      expect(
        dispatcher.pending(_seat, permission.id),
        same(permissionResponse),
      );

      publisher.publish(
        testEnvelope(_seat, 1, contracts.PermissionRequested(permission)),
      );
      publisher.publish(
        testEnvelope(_seat, 2, contracts.QuestionRequested(question)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((request) => request.interaction), [
        permission,
        question,
      ]);

      const reply = contracts.SeatInteractionResponse(
        interactionId: 'permission',
        payload: {'optionId': 'allow'},
      );
      dispatcher.respond(_seat, reply);
      dispatcher.respond(_seat, reply);
      expect(await permissionResponse, same(reply));
      dispatcher.respond(
        _seat,
        const contracts.SeatInteractionResponse(
          interactionId: 'question',
          payload: {'answer': 'yes'},
        ),
      );
      expect((await questionResponse).payload, {'answer': 'yes'});

      await dispatcher.close();
      await subscription.cancel();
      await publisher.close();
    },
  );

  test('duplicate request id is registered and emitted only once', () async {
    final publisher = BroadcastEventPublisher();
    final dispatcher = InteractionDispatcher(publisher: publisher);
    final requests = <InteractionRequest>[];
    final subscription = dispatcher.requests.listen(requests.add);
    final interaction = _interaction(
      'same',
      contracts.SeatInteractionKind.permission,
    );
    final response = dispatcher.pending(_seat, 'same');

    publisher.publish(
      testEnvelope(_seat, 1, contracts.PermissionRequested(interaction)),
    );
    publisher.publish(
      testEnvelope(_seat, 2, contracts.PermissionRequested(interaction)),
    );
    await Future<void>.delayed(Duration.zero);

    expect(requests.map((request) => request.interaction), [interaction]);
    const reply = contracts.SeatInteractionResponse(
      interactionId: 'same',
      payload: {'cancelled': true},
    );
    dispatcher.respond(_seat, reply);
    expect(await response, reply);
    await dispatcher.close();
    await subscription.cancel();
    await publisher.close();
  });

  test('same interaction id on different seats stays independent', () async {
    final publisher = BroadcastEventPublisher();
    final dispatcher = InteractionDispatcher(publisher: publisher);
    const otherSeat = EventSeatRef(sessionId: 's', memberId: 'other');
    final interaction = _interaction(
      'same',
      contracts.SeatInteractionKind.permission,
    );
    final first = dispatcher.pending(_seat, interaction.id);
    final second = dispatcher.pending(otherSeat, interaction.id);

    publisher.publish(
      testEnvelope(_seat, 1, contracts.PermissionRequested(interaction)),
    );
    publisher.publish(
      testEnvelope(otherSeat, 1, contracts.PermissionRequested(interaction)),
    );
    await Future<void>.delayed(Duration.zero);

    const reply = contracts.SeatInteractionResponse(
      interactionId: 'same',
      payload: {'optionId': 'allow'},
    );
    dispatcher.respond(otherSeat, reply);
    expect(await second, reply);
    await expectLater(
      first.timeout(const Duration(milliseconds: 10)),
      throwsA(isA<TimeoutException>()),
    );
    dispatcher.respond(_seat, reply);
    expect(await first, reply);

    await dispatcher.close();
    await publisher.close();
  });

  test(
    'typed resolution completes with the actual response and marks seen',
    () async {
      final publisher = BroadcastEventPublisher();
      final dispatcher = InteractionDispatcher(publisher: publisher);
      final requests = <InteractionRequest>[];
      final subscription = dispatcher.requests.listen(requests.add);
      const interactionId = 'permission';
      final pending = dispatcher.pending(_seat, interactionId);
      publisher.publish(
        testEnvelope(
          _seat,
          1,
          contracts.PermissionRequested(
            _interaction(
              interactionId,
              contracts.SeatInteractionKind.permission,
            ),
          ),
        ),
      );
      const response = contracts.SeatInteractionResponse(
        interactionId: interactionId,
        payload: {
          'optionId': 'allow',
          'metadata': {'accepted': true},
        },
      );
      publisher.publish(
        testEnvelope(
          _seat,
          2,
          const contracts.InteractionResolved(
            interactionId: interactionId,
            response: response,
          ),
        ),
      );

      expect(await pending, same(response));
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(1));
      await _expectSeen(dispatcher, _seat, interactionId);

      publisher.publish(
        testEnvelope(
          _seat,
          3,
          contracts.PermissionRequested(
            _interaction(
              interactionId,
              contracts.SeatInteractionKind.permission,
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(1));

      await dispatcher.close();
      await subscription.cancel();
      await publisher.close();
    },
  );

  test(
    'resolution without response completes with cancelled fallback',
    () async {
      final publisher = BroadcastEventPublisher();
      final dispatcher = InteractionDispatcher(publisher: publisher);
      final first = dispatcher.pending(_seat, 'first');
      final second = dispatcher.pending(_seat, 'second');

      publisher.publish(
        testEnvelope(
          _seat,
          1,
          const contracts.InteractionResolved(interactionId: 'first'),
        ),
      );
      publisher.publish(
        testEnvelope(
          _seat,
          2,
          const contracts.InteractionResolved(interactionId: 'second'),
        ),
      );

      expect(await first, _cancelled('first'));
      expect(await second, _cancelled('second'));
      await _expectSeen(dispatcher, _seat, 'first');
      await _expectSeen(dispatcher, _seat, 'second');
      await dispatcher.close();
      await publisher.close();
    },
  );

  for (final entry in <String, contracts.AgentEvent>{
    'turn started': const contracts.TurnStarted(deliveryId: 'd1'),
    'turn completed': const contracts.TurnCompleted(deliveryId: 'd1'),
    'turn cancelled': const contracts.TurnCancelled(deliveryId: 'd1'),
    'turn failed': const contracts.TurnFailed(
      deliveryId: 'd1',
      message: 'boom',
    ),
    'session ended': const contracts.SessionEnded(reason: 'closed'),
  }.entries) {
    test('${entry.key} cancels only interactions for its seat', () async {
      final publisher = BroadcastEventPublisher();
      final dispatcher = InteractionDispatcher(publisher: publisher);
      const otherSeat = EventSeatRef(sessionId: 's', memberId: 'other');
      final first = dispatcher.pending(_seat, 'first');
      final second = dispatcher.pending(_seat, 'second');
      final other = dispatcher.pending(otherSeat, 'first');

      publisher.publish(testEnvelope(_seat, 1, entry.value));

      expect(await first, _cancelled('first'));
      expect(await second, _cancelled('second'));
      await _expectSeen(dispatcher, _seat, 'first');
      await _expectSeen(dispatcher, _seat, 'second');
      await expectLater(
        other.timeout(const Duration(milliseconds: 10)),
        throwsA(isA<TimeoutException>()),
      );

      publisher.publish(
        testEnvelope(otherSeat, 2, const contracts.SessionEnded()),
      );
      expect(await other, _cancelled('first'));
      await dispatcher.close();
      await publisher.close();
    });
  }

  test('non interaction and auth events do not create requests', () async {
    final publisher = BroadcastEventPublisher();
    final dispatcher = InteractionDispatcher(publisher: publisher);
    final requests = <InteractionRequest>[];
    final subscription = dispatcher.requests.listen(requests.add);

    publisher.publish(
      testEnvelope(_seat, 1, const contracts.TextDelta('hello')),
    );
    publisher.publish(
      testEnvelope(_seat, 2, const contracts.AuthRequired('login')),
    );
    await Future<void>.delayed(Duration.zero);

    expect(requests, isEmpty);
    await dispatcher.close();
    await subscription.cancel();
    await publisher.close();
  });

  test('close does not wait for a paused request subscriber', () async {
    final publisher = BroadcastEventPublisher();
    final dispatcher = InteractionDispatcher(publisher: publisher);
    final subscription = dispatcher.requests.listen((_) {})..pause();

    await dispatcher.close().timeout(const Duration(seconds: 1));
    subscription.resume();
    await subscription.cancel();
    await publisher.close();
  });

  test(
    'close cancels subscription fails pending replies and closes requests',
    () async {
      final publisher = BroadcastEventPublisher();
      final dispatcher = InteractionDispatcher(publisher: publisher);
      final pending = dispatcher.pending(_seat, 'pending');
      final failure = expectLater(pending, throwsStateError);
      final done = dispatcher.requests.drain();

      final closing = dispatcher.close();
      expect(dispatcher.close(), same(closing));
      await closing;
      await failure;
      await done;

      publisher.publish(
        testEnvelope(
          _seat,
          1,
          contracts.PermissionRequested(
            _interaction(
              'after-close',
              contracts.SeatInteractionKind.permission,
            ),
          ),
        ),
      );
      await expectLater(
        dispatcher.pending(_seat, 'after-close'),
        throwsStateError,
      );
      await publisher.close();
    },
  );
}

const _seat = EventSeatRef(sessionId: 's', memberId: 'm');

Matcher _cancelled(String interactionId) =>
    isA<contracts.SeatInteractionResponse>()
        .having(
          (response) => response.interactionId,
          'interactionId',
          interactionId,
        )
        .having((response) => response.payload, 'payload', {'cancelled': true});

Future<void> _expectSeen(
  InteractionDispatcher dispatcher,
  EventSeatRef seat,
  String interactionId,
) async {
  await expectLater(dispatcher.pending(seat, interactionId), throwsStateError);
}

contracts.SeatInteraction _interaction(
  String id,
  contracts.SeatInteractionKind kind,
) =>
    contracts.SeatInteraction(id: id, kind: kind, title: id, options: const []);
