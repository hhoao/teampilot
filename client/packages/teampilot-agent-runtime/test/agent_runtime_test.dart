import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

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
}

final _seat = SeatRef(sessionId: 's', memberId: 'm');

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
    security: const SecurityPolicyRequest(
      policy: LaunchSecurityPolicy.fullAccess,
    ),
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
  security: const SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(planeId: 'home', revision: 1),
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

AgentRuntime _runtime(String id) {
  final idGenerator = _IdGenerator();
  return AgentRuntime(
    registry: _registry(id),
    services: _FakeServices(),
    connector: _FakeConnector(),
    recovery: _FakeRecovery(),
    logger: _FakeLogger(),
    idGenerator: idGenerator.call,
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
      environment: const EnvironmentRevision(planeId: 'home', revision: 1),
    ),
  );
}

final class _FakeServices implements AgentHostServices {}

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
  @override
  Future<SeatChannel> connect(SeatBinding binding) async => _FakeChannel();
}

final class _FakeChannel implements SeatChannel {
  final controller = StreamController<SeatSignal>.broadcast();

  @override
  Stream<SeatSignal> get signals => controller.stream;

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
