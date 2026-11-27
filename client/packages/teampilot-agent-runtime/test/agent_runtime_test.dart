import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_event_test_support.dart';

void main() {
  test('agent runtimes isolate seat maps and services', () async {
    final a = _runtime('a');
    final b = _runtime('b');
    final seatA = a.createSeat(_binding, _seat);

    expect(a.seat(_seat), same(seatA));
    expect(b.seat(_seat), isNull);

    await a.dispose();
    expect(seatA.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(b.seat(_seat), isNull);
    await b.dispose();
  });

  test('runtime construction rejects missing required host ports', () {
    expect(
      () => _runtime('missing-port', services: const _MissingServices()),
      throwsA(isA<AgentConfigurationException>()),
    );
  });

  test('rejects seats bound to another environment revision', () async {
    final runtime = _runtime('isolated');
    addTearDown(runtime.dispose);
    final otherEnvironment = SeatBinding(
      agentId: _binding.agentId,
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 2,
        rootIdentity: '/test-home',
      ),
      workTarget: _binding.workTarget,
      protocol: _binding.protocol,
      transport: _binding.transport,
      launchPlanDigest: _binding.launchPlanDigest,
      securityPolicy: _binding.securityPolicy,
      launchSnapshot: _binding.launchSnapshot,
    );

    expect(() => runtime.createSeat(otherEnvironment, _seat), throwsStateError);
    expect(runtime.seat(_seat), isNull);
  });

  test('rejects seats bound to another storage root at the same revision', () {
    final runtime = _runtime('root-isolated');
    addTearDown(runtime.dispose);
    final otherRoot = SeatBinding(
      agentId: _binding.agentId,
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 1,
        rootIdentity: '/other-home',
      ),
      workTarget: _binding.workTarget,
      protocol: _binding.protocol,
      transport: _binding.transport,
      launchPlanDigest: _binding.launchPlanDigest,
      securityPolicy: _binding.securityPolicy,
      launchSnapshot: _binding.launchSnapshot,
    );

    expect(() => runtime.createSeat(otherRoot, _seat), throwsStateError);
  });

  test('owns event wiring and drains final events before disposal', () async {
    final journal = MemoryEventJournal();
    final publisher = BroadcastEventPublisher();
    final projection = TestRuntimeProjection();
    final connector = _FakeConnector();
    await journal.append(
      EventDraft(
        seat: _eventSeat,
        agentId: const AgentId('fake'),
        source: EventSource.runtime,
        occurredAt: _clock(),
        payload: const contracts.SessionStarted(),
      ),
    );
    final runtime = _runtime(
      'events',
      journal: journal,
      publisher: publisher,
      projections: [projection],
      connector: connector,
    );

    expect(runtime.events, same(publisher));
    final seat = runtime.createSeat(_binding, _seat);
    await _waitFor(() => projection.state.sequence == 1);

    final starting = seat.start();
    await Future<void>.delayed(Duration.zero);
    connector.channels.single.emit(
      const SeatReadySignal(nativeSessionId: 'native-1'),
    );
    await starting;
    connector.channels.single.emitContent(
      SeatContentEvent(
        payload: const contracts.TurnStarted(deliveryId: 'd1'),
        nativeEventId: 'turn-1',
      ),
    );
    await _waitFor(() => projection.state.activeDeliveryId == 'd1');

    final publisherDone = publisher.events.drain();
    final firstDispose = runtime.dispose();
    final secondDispose = runtime.dispose();
    expect(secondDispose, same(firstDispose));
    await firstDispose;
    await publisherDone;

    expect(seat.snapshot.lifecycle, SeatLifecycleState.disposed);
    expect(connector.channels.single.closeCalls, 1);
    expect(projection.state.sessionEnded, isTrue);
    expect(projection.state.presence, ProjectionPresence.ended);
  });

  test(
    'public interaction API routes replies and native typed resolution',
    () async {
      final journal = MemoryEventJournal();
      final publisher = BroadcastEventPublisher();
      final connector = _FakeConnector();
      final published = <EventEnvelope>[];
      final subscription = publisher.events.listen(published.add);
      final runtime = _runtime(
        'interactions',
        journal: journal,
        publisher: publisher,
        connector: connector,
      );
      addTearDown(subscription.cancel);
      addTearDown(runtime.dispose);
      final seat = runtime.createSeat(_binding, _seat);
      final starting = seat.start();
      await Future<void>.delayed(Duration.zero);
      connector.channels.single.emit(const SeatReadySignal());
      await starting;

      const interaction = contracts.SeatInteraction(
        id: 'permission',
        kind: contracts.SeatInteractionKind.permission,
        title: 'Allow?',
        options: [],
      );
      final requestFuture = runtime.interactionRequests.first;
      final pending = runtime.pendingInteraction(_eventSeat, interaction.id);
      expect(
        runtime.pendingInteraction(_eventSeat, interaction.id),
        same(pending),
      );
      connector.channels.single.emit(
        const InteractionRequestedSignal(interaction),
      );
      final request = await requestFuture;
      expect(request.seat, _eventSeat);
      expect(request.interaction, interaction);

      final reply = contracts.SeatInteractionResponse(
        interactionId: 'permission',
        payload: {'optionId': 'allow'},
      );
      await runtime.respond(_eventSeat, reply);
      expect(connector.channels.single.responses, [reply]);
      expect(await pending, same(reply));
      await expectLater(
        runtime.pendingInteraction(_eventSeat, interaction.id),
        throwsStateError,
      );

      connector.channels.single.emit(
        InteractionResolvedSignal(interactionId: 'permission', response: reply),
      );
      final resolution = contracts.InteractionResolved(
        interactionId: 'permission',
        response: reply,
      );
      await _waitFor(
        () => published.any((event) => event.payload == resolution),
      );
      final resolutions = (await journal.replay(_eventSeat).toList()).where(
        (event) => event.payload is contracts.InteractionResolved,
      );
      expect(resolutions, hasLength(1));
      expect(resolutions.single.payload, resolution);
      expect(resolutions.single.source, EventSource.runtime);

      await runtime.dispose();
    },
  );

  test('owns and closes an injected history reader', () async {
    final history = _HistoryReader();
    final runtime = _runtime('history', historyReader: history);

    expect(runtime.history, same(history));
    await runtime.dispose();
    await runtime.dispose();
    expect(history.closeCalls, 1);
  });

  test('closing a seat detaches its projection runner', () async {
    final publisher = BroadcastEventPublisher();
    final projection = TestRuntimeProjection();
    final runtime = _runtime(
      'close-seat',
      publisher: publisher,
      projections: [projection],
    );
    runtime.createSeat(_binding, _seat);
    await Future<void>.delayed(Duration.zero);

    await runtime.closeSeat(_seat);
    publisher.publish(
      testEnvelope(_eventSeat, 2, const contracts.SessionStarted()),
    );
    await Future<void>.delayed(Duration.zero);

    expect(projection.state.sequence, 1);
    expect(projection.state.sessionEnded, isTrue);
    await runtime.dispose();
  });
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition was not met');
}

DateTime _clock() => DateTime.utc(2026, 11, 27);

final _seat = SeatRef(sessionId: 's', memberId: 'm');
const _eventSeat = EventSeatRef(sessionId: 's', memberId: 'm');

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final _launchPlan = LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: _workTarget,
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: [],
    environment: {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: false,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: _launchPlan.digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
);

AgentRuntime _runtime(
  String id, {
  RuntimeEventJournal? journal,
  EventPublisher? publisher,
  List<RuntimeProjection> projections = const [],
  SeatConnector? connector,
  HistoryReader? historyReader,
  AgentHostServices? services,
}) {
  final idGenerator = _IdGenerator();
  return AgentRuntime(
    registry: _registry(id),
    services: services ?? _FakeServices(),
    environment: _binding.environment,
    connector: connector ?? _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    journal: journal ?? MemoryEventJournal(),
    publisher: publisher ?? BroadcastEventPublisher(),
    clock: _clock,
    idGenerator: idGenerator.call,
    projections: projections,
    historyReader: historyReader,
  );
}

AgentRegistry _registry(String id) {
  final descriptor = _FakeDescriptor(AgentId(id));
  return AgentRegistry.fromDescriptors(
    // The shared binding names AgentId('fake'); register it alongside this
    // runtime's flavor id so createSeat's registry gate accepts the binding.
    [descriptor, _FakeDescriptor(const AgentId('fake'))],
    context: AgentBuildContext(
      services: _FakeServices(),
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 1,
        rootIdentity: '/test-home',
      ),
    ),
  );
}

final class _HistoryReader implements HistoryReader {
  int closeCalls = 0;

  @override
  Future<void> close() async {
    closeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _FakeServices implements AgentHostServices {
  @override
  bool supports(Type port) => port == _FakeServices;
}

final class _MissingServices implements AgentHostServices {
  const _MissingServices();

  @override
  bool supports(Type port) => false;
}

final class _FakeDescriptor implements AgentDescriptor {
  _FakeDescriptor(this.id);

  @override
  final AgentId id;

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake-engine',
    flavorId: id.value,
    supportedAgentVersions: {'1.0.0'},
    supportedProtocols: {AgentProtocol.acp},
    supportedTransports: {ExecutionTransport.localPipe},
    compatibleLaunches: {
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: {_FakeServices},
    capabilities: const [],
    metadata: AgentMetadata(
      displayName: id.value,
      icon: 'fake.svg',
      usageCategory: 'cli',
    ),
  );

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake',
    preferencesPathKey: 'fake',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, manifest);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.id, this.manifest);

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;

  @override
  List<AgentCapability> get capabilities => const [
    _FakeProtocolCapability(),
    _FakeTransportCapability(),
  ];
}

final class _FakeProtocolCapability implements ProtocolCapability {
  const _FakeProtocolCapability();

  @override
  AgentProtocol get protocol => AgentProtocol.acp;
}

final class _FakeTransportCapability implements TransportCapability {
  const _FakeTransportCapability();

  @override
  Set<ProtocolTransportPair> get supportedLaunches => {
    const ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  };
}

final class _FakeConnector implements SeatConnector {
  final channels = <_FakeChannel>[];

  @override
  Future<SeatChannel> connect(SeatBinding binding) async {
    final channel = _FakeChannel();
    channels.add(channel);
    return channel;
  }
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast(sync: true);
  final contentController = StreamController<SeatContentEvent>.broadcast(
    sync: true,
  );
  final responses = <SeatInteractionResponse>[];
  int closeCalls = 0;

  @override
  Stream<SeatSignal> get signals => controller.stream;

  @override
  Stream<SeatContentEvent> get events => contentController.stream;

  void emit(SeatSignal signal) => controller.add(signal);

  void emitContent(SeatContentEvent content) => contentController.add(content);

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {
    responses.add(response);
  }

  @override
  Future<void> close() async {
    closeCalls++;
    await controller.close();
    await contentController.close();
  }
}

final class _FakeRecovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _FakeLogger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}

final class _IdGenerator {
  int _value = 0;

  String call() => 'generated-${++_value}';
}
