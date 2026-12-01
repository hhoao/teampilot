import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  test(
    'composite connector resolves applies opens attaches and returns channel',
    () async {
      final events = <String>[];
      final transport = _FakeTransport(events);
      final driver = _FakeDriver(events);
      final resolver = _FakeResolver(events: events);
      final applier = _FakeApplier(events);
      final connector = CompositeSeatConnector(
        transport: transport,
        driver: driver,
        launchPlanResolver: resolver,
        planApplier: applier,
      );

      final channel = await connector.connect(_binding);

      expect(resolver.binding, _binding);
      expect(events, ['resolve', 'apply', 'open', 'attach']);
      expect(applier.plans, [same(_launchPlan.config)]);
      expect(transport.openCalls, 1);
      expect(transport.spawn, same(_launchPlan.spawn));
      expect(driver.channel, same(transport.channel));
      expect(
        driver.context,
        ProtocolSessionContext(
          protocol: AgentProtocol.acp,
          launchPlanDigest: _binding.launchPlanDigest,
          securityPolicy: LaunchSecurityPolicy.fullAccess,
        ),
      );
      expect(driver.context, isNot(same(_binding)));
      expect(channel, same(driver.seatChannel));
      expect(
        transport.channel.closeCalls,
        0,
        reason: 'a successful attach must not close the byte channel',
      );
    },
  );

  test('attach failure closes the byte channel', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver()..fail = true;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchPlanResolver: _FakeResolver(),
      planApplier: _FakeApplier(),
    );

    await expectLater(connector.connect(_binding), throwsA(isA<StateError>()));
    expect(transport.channel.closeCalls, 1);
  });

  test('attach error survives a failing byte-channel cleanup', () async {
    final transport = _FakeTransport();
    final attachError = StateError('attach failed');
    transport.channel.closeError = StateError('cleanup failed');
    final driver = _FakeDriver()..error = attachError;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchPlanResolver: _FakeResolver(),
      planApplier: _FakeApplier(),
    );

    await expectLater(connector.connect(_binding), throwsA(same(attachError)));
    expect(transport.channel.closeCalls, 1);
  });

  test('apply failure does not open the transport', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver();
    final applyError = const PlanApplyException('apply failed');
    final applier = _FakeApplier()..error = applyError;
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchPlanResolver: _FakeResolver(),
      planApplier: applier,
    );

    await expectLater(connector.connect(_binding), throwsA(same(applyError)));
    expect(applier.plans, [same(_launchPlan.config)]);
    expect(transport.openCalls, 0);
    expect(driver.channel, isNull);
  });

  test('digest mismatch neither applies nor opens the transport', () async {
    final transport = _FakeTransport();
    final driver = _FakeDriver();
    final applier = _FakeApplier();
    final connector = CompositeSeatConnector(
      transport: transport,
      driver: driver,
      launchPlanResolver: _FakeResolver(),
      planApplier: applier,
    );

    await expectLater(
      connector.connect(_bindingWithDigest(_differentPlan.digest)),
      throwsStateError,
    );
    expect(applier.plans, isEmpty);
    expect(transport.openCalls, 0);
    expect(driver.channel, isNull);
  });
}

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
);

final _launchSnapshot = SeatLaunchSnapshot(
  agentId: const AgentId('fake'),
  flavorId: 'fake',
  provider: ProviderSelection(id: 'fake'),
  model: const ModelSelection(id: 'fake', providerId: 'fake'),
  security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
);

final _launchPlan = _plan();
final _differentPlan = _plan(arguments: ['--different']);

final _binding = _bindingWithDigest(_launchPlan.digest);

SeatBinding _bindingWithDigest(String digest) => SeatBinding(
  agentId: const AgentId('fake'),
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
  workTarget: _workTarget,
  protocol: AgentProtocol.acp,
  transport: ExecutionTransport.localPipe,
  launchPlanDigest: digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: _launchSnapshot,
);

LaunchPlan _plan({List<String> arguments = const ['--acp']}) => LaunchPlan(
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
    arguments: arguments,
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
    workRoot: RootedPath.inPlane('/work', addressing: PathAddressing.posix),
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.acp),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final class _FakeTransport implements ByteTransport {
  _FakeTransport([this._events]);

  final List<String>? _events;
  final channel = _FakeByteChannel();
  SpawnPlan? spawn;
  int openCalls = 0;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    openCalls++;
    spawn = plan;
    _events?.add('open');
    return channel;
  }
}

final class _FakeByteChannel implements ByteChannel {
  final inputController = StreamController<Uint8List>.broadcast();
  final stderrController = StreamController<Uint8List>.broadcast();
  final exit = Completer<int>();
  int closeCalls = 0;
  Object? closeError;

  @override
  Stream<Uint8List> get input => inputController.stream;

  @override
  Stream<Uint8List> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  void write(Uint8List data) {}

  @override
  Future<void> closeInput() async {
    throw UnsupportedError('This fake does not support stdin half-close');
  }

  @override
  Future<void> close() async {
    closeCalls++;
    if (!exit.isCompleted) exit.complete(0);
    final error = closeError;
    if (error != null) throw error;
  }
}

final class _FakeResolver implements LaunchPlanResolver {
  _FakeResolver({List<String>? events}) : _events = events;

  final List<String>? _events;
  SeatBinding? binding;

  @override
  LaunchPlan resolve(SeatBinding binding) {
    this.binding = binding;
    _events?.add('resolve');
    return _launchPlan;
  }
}

final class _FakeApplier implements PlanApplier {
  _FakeApplier([this._events]);

  final List<String>? _events;
  final plans = <ApplyPlan>[];
  Object? error;

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async {
    plans.add(plan);
    _events?.add('apply');
    final failure = error;
    if (failure != null) throw failure;
    return ApplyResult(status: ApplyStatus.completed);
  }
}

final class _FakeDriver implements ProtocolDriver {
  _FakeDriver([this._events]);

  final List<String>? _events;
  ByteChannel? channel;
  ProtocolSessionContext? context;
  bool fail = false;
  Object? error;
  final seatChannel = _FakeSeatChannel();

  @override
  Future<SeatChannel> attach(
    ByteChannel channel,
    ProtocolSessionContext context,
  ) async {
    this.channel = channel;
    this.context = context;
    _events?.add('attach');
    final failure = error ?? (fail ? StateError('attach failed') : null);
    if (failure != null) throw failure;
    return seatChannel;
  }
}

final class _FakeSeatChannel implements SeatChannel {
  @override
  Stream<SeatSignal> get signals => const Stream.empty();

  @override
  Stream<SeatContentEvent> get events => const Stream.empty();

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async =>
      const SeatSubmissionResult(status: SeatSubmissionStatus.submitted);

  @override
  Future<void> cancel(SeatCancelRequest request) async {}

  @override
  Future<void> respond(SeatInteractionResponse response) async {}

  @override
  Future<void> close() async {}
}
