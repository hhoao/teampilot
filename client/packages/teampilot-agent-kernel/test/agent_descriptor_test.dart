import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('descriptor exposes portable executable policy', () {
    const descriptor = _FakeDescriptor();

    expect(descriptor.id, const AgentId('fake'));
    expect(descriptor.manifest.metadata.displayName, 'Fake');
    expect(
      descriptor.createExecutablePolicy().defaultExecutableName,
      'fake-bin',
    );
  });

  test('descriptor creates a definition from the supplied context', () {
    const descriptor = _FakeDescriptor();
    final context = AgentBuildContext(
      services: _FakeHostServices(),
      environment: const EnvironmentRevision(
        planeId: 'home',
        revision: 1,
        rootIdentity: '/test-home',
      ),
    );

    final definition = descriptor.createDefinition(context);

    expect(definition.id, descriptor.id);
    expect(definition.manifest, descriptor.manifest);
    expect(definition.capabilities, hasLength(3));
  });
}

final class _FakeHostServices implements AgentHostServices {
  const _FakeHostServices();

  @override
  bool supports(Type port) => false;
}

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(context);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this.context);

  final AgentBuildContext context;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest;

  @override
  List<AgentCapability> get capabilities => const [
    _FakeProtocolCapability(),
    _FakeTransportCapability(),
    _FakeCapability(),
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
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  };
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final _manifest = AgentManifest(
  engineId: 'fake-engine',
  flavorId: 'fake',
  supportedAgentVersions: {'1.0.0'},
  supportedProtocols: {AgentProtocol.acp},
  supportedTransports: {ExecutionTransport.localPipe},
  compatibleLaunches: {
    const ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: {_FakeHostServices},
  capabilities: [
    CapabilitySpec(
      key: const CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {ProductRole.simple},
    ),
  ],
  metadata: const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    usageCategory: 'cli',
  ),
);
