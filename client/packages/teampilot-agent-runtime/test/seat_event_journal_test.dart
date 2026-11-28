import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test('seat event ingress journals before publishing', () async {
    final journal = _GatedJournal();
    final publisher = BroadcastEventPublisher();
    final published = <EventEnvelope>[];
    final subscription = publisher.events.listen(published.add);
    final ingress = RuntimeEventIngress(
      journal: journal,
      publisher: publisher,
      idGenerator: () => 'unused',
      clock: _clock,
    );
    final draft = EventDraft(
      seat: _eventSeat,
      agentId: const AgentId('fake'),
      source: EventSource.acp,
      occurredAt: _clock(),
      payload: const contracts.TextDelta('hello'),
    );

    final pending = ingress.ingest(draft);
    await journal.started.future;
    expect(published, isEmpty);
    expect(await journal.replay(_eventSeat).toList(), [journal.stored]);
    journal.gate.complete(journal.stored);

    expect(await pending, journal.stored);
    await Future<void>.delayed(Duration.zero);
    expect(published, [journal.stored]);
    await ingress.close();
    await subscription.cancel();
  });

  for (final protocol in AgentProtocol.values) {
    test('channel content preserves identity metadata for $protocol', () async {
      final harness = RuntimeEventHarness();
      final connector = _Connector();
      final runtime = _runtime(connector, harness, protocol: protocol);
      final channel = await _start(runtime, connector);
      final cursor = EventCursor(source: _source(protocol), value: 'cursor-1');
      final occurredAt = DateTime.utc(2026, 11, 26, 12);
      final received = harness.publisher.events.firstWhere(
        (event) => event.nativeEventId == 'native-content',
      );
      channel.emitContent(
        SeatContentEvent(
          payload: const contracts.TextDelta('hello'),
          sourceCursor: cursor,
          nativeEventId: 'native-content',
          occurredAt: occurredAt,
        ),
      );
      final envelope = await received;

      expect(envelope.seat, _eventSeat);
      expect(envelope.agentId, const AgentId('fake'));
      expect(envelope.source, _source(protocol));
      expect(envelope.occurredAt, occurredAt);
      expect(envelope.sourceCursor, cursor);
      expect(envelope.nativeEventId, 'native-content');
      expect(envelope.payload, const contracts.TextDelta('hello'));
      expect(
        await harness.journal.replay(_eventSeat).toList(),
        contains(envelope),
      );
      await runtime.dispose();
      await harness.close();
    });
  }

  test(
    'channel content uses the injected clock when timestamp is absent',
    () async {
      final harness = RuntimeEventHarness();
      final connector = _Connector();
      final runtime = _runtime(connector, harness);
      final channel = await _start(runtime, connector);
      final received = harness.publisher.events.firstWhere(
        (event) => event.nativeEventId == 'no-time',
      );

      channel.emitContent(
        const SeatContentEvent(
          payload: contracts.TextDelta('hello'),
          nativeEventId: 'no-time',
        ),
      );

      expect((await received).occurredAt, _clock());
      await runtime.dispose();
      await harness.close();
    },
  );

  test('late content from an old channel generation is rejected', () async {
    final harness = RuntimeEventHarness();
    final connector = _Connector();
    final runtime = _runtime(connector, harness);
    final oldChannel = await _start(runtime, connector);
    final reconnecting = runtime.reconnect();
    await _waitFor(() => connector.channels.length == 2);
    final currentChannel = connector.channels.last;
    currentChannel.emit(const SeatReadySignal());
    await reconnecting;
    final received = harness.publisher.events.firstWhere(
      (event) => event.nativeEventId == 'current',
    );

    oldChannel.emitContent(
      const SeatContentEvent(
        payload: contracts.TextDelta('stale'),
        nativeEventId: 'stale',
      ),
    );
    currentChannel.emitContent(
      const SeatContentEvent(
        payload: contracts.TextDelta('current'),
        nativeEventId: 'current',
      ),
    );
    await received;
    await _barrier(harness.ingress);

    final replay = await harness.journal.replay(_eventSeat).toList();
    expect(replay.where((event) => event.nativeEventId == 'stale'), isEmpty);
    expect(
      replay.where((event) => event.nativeEventId == 'current'),
      hasLength(1),
    );
    await runtime.dispose();
    await harness.close();
  });

  test(
    'runtime control transitions emit typed lifecycle and turn events',
    () async {
      final harness = RuntimeEventHarness();
      final connector = _Connector();
      final recovery = _Recovery(SeatRecoveryOutcome.needsUserAction);
      final runtime = _runtime(connector, harness, recovery: recovery);
      final channel = await _start(runtime, connector);
      final first = runtime.submitPrompt(_prompt('d1'));
      await _waitFor(
        () =>
            runtime.snapshot.activeDelivery?.state ==
            contracts.PromptDeliveryState.submitted,
      );
      channel.emit(
        const PromptAcknowledgedSignal(
          deliveryId: 'd1',
          nativeRequestId: 'request-1',
        ),
      );
      channel.emit(const TurnStartedSignal(deliveryId: 'd1'));
      channel.emit(
        InteractionRequestedSignal(
          _interaction('permission', contracts.SeatInteractionKind.permission),
        ),
      );
      channel.emit(
        InteractionRequestedSignal(
          _interaction('question', contracts.SeatInteractionKind.question),
        ),
      );
      channel.emit(const TurnCompletedSignal(deliveryId: 'd1'));
      await first;

      final second = runtime.submitPrompt(_prompt('d2'));
      await _waitFor(
        () =>
            runtime.snapshot.activeDelivery?.state ==
            contracts.PromptDeliveryState.submitted,
      );
      channel.emit(const TurnStartedSignal(deliveryId: 'd2'));
      channel.emit(const TurnCancelledSignal(deliveryId: 'd2'));
      await second;

      final third = runtime.submitPrompt(_prompt('d3'));
      await _waitFor(
        () =>
            runtime.snapshot.activeDelivery?.state ==
            contracts.PromptDeliveryState.submitted,
      );
      channel.emit(const TurnStartedSignal(deliveryId: 'd3'));
      channel.emit(const TurnFailedSignal(deliveryId: 'd3', message: 'boom'));
      await third;
      channel.emit(const AuthRequiredSignal(message: 'login'));
      await _waitFor(
        () => runtime.snapshot.lifecycle == SeatLifecycleState.ended,
      );
      await _barrier(harness.ingress);

      final payloads = harness.published
          .where((event) => event.source == EventSource.runtime)
          .map((event) => event.payload)
          .toList();
      expect(payloads, [
        isA<contracts.SessionStarted>(),
        isA<contracts.PromptAcknowledged>(),
        isA<contracts.TurnStarted>(),
        isA<contracts.PermissionRequested>(),
        isA<contracts.QuestionRequested>(),
        isA<contracts.TurnCompleted>(),
        isA<contracts.TurnStarted>(),
        isA<contracts.TurnCancelled>(),
        isA<contracts.TurnStarted>(),
        isA<contracts.TurnFailed>(),
        isA<contracts.AuthRequired>(),
        isA<contracts.SessionEnded>(),
      ]);
      expect(
        payloads.whereType<contracts.SessionStarted>().single.nativeSessionId,
        'native-1',
      );
      expect(
        payloads
            .whereType<contracts.PromptAcknowledged>()
            .single
            .nativeRequestId,
        'request-1',
      );
      await runtime.dispose();
      await harness.close();
    },
  );

  for (final response in <contracts.SeatInteractionResponse?>[
    const contracts.SeatInteractionResponse(
      interactionId: 'permission',
      payload: {
        'optionId': 'allow',
        'metadata': {'accepted': true},
      },
    ),
    null,
  ]) {
    test(
      'seat journals typed resolution only for matching pending $response',
      () async {
        final harness = RuntimeEventHarness();
        final connector = _Connector();
        final runtime = _runtime(connector, harness);
        final channel = await _start(runtime, connector);
        const interaction = contracts.SeatInteraction(
          id: 'permission',
          kind: contracts.SeatInteractionKind.permission,
          title: 'Allow?',
          options: [],
        );
        channel.emit(const InteractionRequestedSignal(interaction));
        await _waitFor(
          () => harness.published.any(
            (event) => event.payload is contracts.PermissionRequested,
          ),
        );
        expect(runtime.snapshot.pendingInteraction, interaction);

        channel.emit(const InteractionResolvedSignal(interactionId: 'other'));
        await _barrier(harness.ingress);
        expect(runtime.snapshot.pendingInteraction, interaction);
        expect(
          (await harness.journal.replay(_eventSeat).toList()).where(
            (event) => event.payload is contracts.InteractionResolved,
          ),
          isEmpty,
        );

        channel.emit(
          InteractionResolvedSignal(
            interactionId: interaction.id,
            response: response,
          ),
        );
        final expected = contracts.InteractionResolved(
          interactionId: interaction.id,
          response: response,
        );
        await _waitFor(
          () => harness.published.any((event) => event.payload == expected),
        );
        expect(runtime.snapshot.pendingInteraction, isNull);

        final resolutions = (await harness.journal.replay(_eventSeat).toList())
            .where((event) => event.payload is contracts.InteractionResolved)
            .toList();
        expect(resolutions, hasLength(1));
        expect(resolutions.single.source, EventSource.runtime);
        expect(resolutions.single.payload, expected);
        expect(harness.published, contains(resolutions.single));

        channel.emit(InteractionResolvedSignal(interactionId: interaction.id));
        channel.emit(
          const InteractionResolvedSignal(interactionId: 'never-pending'),
        );
        await _barrier(harness.ingress);
        expect(
          (await harness.journal.replay(_eventSeat).toList()).where(
            (event) => event.payload is contracts.InteractionResolved,
          ),
          resolutions,
        );

        await runtime.dispose();
        await harness.close();
      },
    );
  }

  test('ingest failure is logged without changing seat snapshots', () async {
    final journal = MemoryEventJournal();
    final harness = RuntimeEventHarness(journal: journal);
    final connector = _Connector();
    final logger = SilentRuntimeLogger();
    final runtime = _runtime(connector, harness, logger: logger);
    final channel = await _start(runtime, connector);
    final snapshots = <SeatSnapshot>[];
    final subscription = runtime.snapshots.listen(snapshots.add);
    journal.failNextAppend = true;

    channel.emitContent(
      const SeatContentEvent(
        payload: contracts.TextDelta('not persisted'),
        nativeEventId: 'failure',
      ),
    );
    await _waitFor(() => logger.errors.isNotEmpty);
    await Future<void>.delayed(Duration.zero);

    expect(logger.errors.single, contains('ingest seat event'));
    expect(snapshots, isEmpty);
    expect(runtime.snapshot.error, isNull);
    expect(runtime.snapshot.lifecycle, SeatLifecycleState.ready);
    await subscription.cancel();
    await runtime.dispose();
    await harness.close();
  });

  test('dispose cancels content subscription and closes the channel', () async {
    final harness = RuntimeEventHarness();
    final connector = _Connector();
    final runtime = _runtime(connector, harness);
    final channel = await _start(runtime, connector);

    await runtime.dispose();
    channel.emitContent(
      const SeatContentEvent(
        payload: contracts.TextDelta('after dispose'),
        nativeEventId: 'after-dispose',
      ),
    );
    await _barrier(harness.ingress);

    expect(channel.closeCalls, 1);
    expect(
      (await harness.journal.replay(_eventSeat).toList()).where(
        (event) => event.nativeEventId == 'after-dispose',
      ),
      isEmpty,
    );
    await harness.close();
  });
}

const _seat = SeatRef(sessionId: 's', memberId: 'm');
const _eventSeat = EventSeatRef(sessionId: 's', memberId: 'm');

SeatRuntime _runtime(
  _Connector connector,
  RuntimeEventHarness harness, {
  AgentProtocol protocol = AgentProtocol.acp,
  SeatRecoveryHandler? recovery,
  AgentRuntimeLogger? logger,
}) => SeatRuntime(
  binding: _binding(protocol),
  seat: _seat,
  connector: connector,
  recovery: recovery ?? _Recovery(SeatRecoveryOutcome.recovered),
  logger: logger ?? SilentRuntimeLogger(),
  eventIngress: harness.ingress,
  clock: _clock,
  idGenerator: () => 'generated',
);

Future<_Channel> _start(SeatRuntime runtime, _Connector connector) async {
  final starting = runtime.start();
  await Future<void>.delayed(Duration.zero);
  final channel = connector.current;
  channel.emit(const SeatReadySignal(nativeSessionId: 'native-1'));
  await starting;
  return channel;
}

PromptRequest _prompt(String id) =>
    PromptRequest(seat: _seat, text: id, idempotencyKey: id);

contracts.SeatInteraction _interaction(
  String id,
  contracts.SeatInteractionKind kind,
) =>
    contracts.SeatInteraction(id: id, kind: kind, title: id, options: const []);

SeatBinding _binding(AgentProtocol protocol) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: WorkTargetRef(
    id: 'local',
    kind: WorkTargetKind.local,
    path: '/work',
    pathStyle: PlanPathStyle.posix,
  ),
  protocol: protocol,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: 'digest',
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: const AgentId('fake'),
    flavorId: 'fake',
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
);

EventSource _source(AgentProtocol protocol) => switch (protocol) {
  AgentProtocol.acp => EventSource.acp,
  AgentProtocol.tui => EventSource.tui,
  AgentProtocol.headless => EventSource.headless,
};

DateTime _clock() => DateTime.utc(2026, 11, 27);

Future<void> _barrier(RuntimeEventIngress ingress) => ingress.ingest(
  EventDraft(
    seat: _eventSeat,
    agentId: const AgentId('fake'),
    source: EventSource.runtime,
    occurredAt: _clock(),
    nativeEventId: 'barrier-${DateTime.now().microsecondsSinceEpoch}',
    payload: const contracts.TextDelta('barrier'),
  ),
);

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition was not met');
}

final class _Connector implements SeatConnector {
  final channels = <_Channel>[];

  _Channel get current => channels.last;

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final channel = _Channel();
    channels.add(channel);
    return channel;
  }
}

final class _Channel implements SeatChannel {
  final signalsController = StreamController<SeatSignal>.broadcast(sync: true);
  final contentController = StreamController<SeatContentEvent>.broadcast(
    sync: true,
  );
  int closeCalls = 0;

  @override
  Stream<SeatSignal> get signals => signalsController.stream;

  @override
  Stream<SeatContentEvent> get events => contentController.stream;

  void emit(SeatSignal signal) => signalsController.add(signal);

  void emitContent(SeatContentEvent content) => contentController.add(content);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

final class _Recovery implements SeatRecoveryHandler {
  _Recovery(this.outcome);

  final SeatRecoveryOutcome outcome;

  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => outcome;
}

final class _GatedJournal implements RuntimeEventJournal {
  final started = Completer<void>();
  final gate = Completer<EventEnvelope>();
  late final stored = testEnvelope(
    _eventSeat,
    1,
    const contracts.TextDelta('hello'),
    source: EventSource.acp,
  );

  @override
  Future<EventEnvelope> append(EventDraft draft) async {
    started.complete();
    return gate.future;
  }

  @override
  Stream<EventEnvelope> replay(EventSeatRef seat, {int afterSequence = 0}) =>
      Stream.value(stored);

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async => [
    _eventSeat,
  ];
}
