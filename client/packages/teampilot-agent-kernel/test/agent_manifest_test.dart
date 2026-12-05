import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('manifest snapshots mutable input collections', () {
    final versions = <String>{'1.0.0'};
    final protocols = <AgentProtocol>{AgentProtocol.acp};
    final transports = <ExecutionTransport>{ExecutionTransport.localPipe};
    final launches = <ProtocolTransportPair>{
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    };
    final ports = <Type>{_FakePort};
    final capabilities = <CapabilitySpec>[
      const CapabilitySpec(
        key: CapabilityKey<_FakeCapability>(),
        cardinality: CapabilityCardinality.exactlyOne,
        stage: CapabilityStage.start,
        roles: {ProductRole.simple},
      ),
    ];

    final manifest = AgentManifest(
      engineId: 'fake-engine',
      flavorId: 'fake',
      supportedAgentVersions: versions,
      supportedProtocols: protocols,
      supportedTransports: transports,
      compatibleLaunches: launches,
      requiredPorts: ports,
      capabilities: capabilities,
      metadata: _metadata,
    );

    versions.add('2.0.0');
    protocols.add(AgentProtocol.tui);
    transports.add(ExecutionTransport.localPty);
    launches.clear();
    ports.clear();
    capabilities.clear();

    expect(manifest.supportedAgentVersions, {'1.0.0'});
    expect(manifest.supportedProtocols, {AgentProtocol.acp});
    expect(manifest.supportedTransports, {ExecutionTransport.localPipe});
    expect(manifest.compatibleLaunches, hasLength(1));
    expect(manifest.requiredPorts, {_FakePort});
    expect(manifest.capabilities, hasLength(1));
  });

  test('manifest rejects a launch pair outside supported sets', () {
    expect(
      () => AgentManifest(
        engineId: 'fake-engine',
        flavorId: 'fake',
        supportedAgentVersions: const {'1.0.0'},
        supportedProtocols: const {AgentProtocol.acp},
        supportedTransports: const {ExecutionTransport.localPipe},
        compatibleLaunches: {
          ProtocolTransportPair(
            protocol: AgentProtocol.tui,
            transport: ExecutionTransport.localPipe,
          ),
        },
        requiredPorts: const {},
        capabilities: const [],
        metadata: _metadata,
      ),
      throwsArgumentError,
    );
  });

  test('manifest rejects duplicate capability keys', () {
    const spec = CapabilitySpec(
      key: CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.optional,
      stage: CapabilityStage.observe,
      roles: {ProductRole.simple},
    );

    expect(
      () => AgentManifest(
        engineId: 'fake-engine',
        flavorId: 'fake',
        supportedAgentVersions: const {'1.0.0'},
        supportedProtocols: const {},
        supportedTransports: const {},
        compatibleLaunches: const {},
        requiredPorts: const {},
        capabilities: const [spec, spec],
        metadata: _metadata,
      ),
      throwsArgumentError,
    );
  });

  test('manifest equality compares all declared facts', () {
    final a = _manifest();
    final b = _manifest();

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(_manifest(flavorId: 'other')));
  });
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
}

final class _FakePort {}

const _metadata = AgentMetadata(
  displayName: 'Fake',
  icon: 'fake.svg',
  usageCategory: 'cli',
);

AgentManifest _manifest({String flavorId = 'fake'}) => AgentManifest(
  engineId: 'fake-engine',
  flavorId: flavorId,
  supportedAgentVersions: const {'1.0.0'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {ExecutionTransport.localPipe},
  compatibleLaunches: {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: const {_FakePort},
  capabilities: const [
    CapabilitySpec(
      key: CapabilityKey<_FakeCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {ProductRole.simple},
    ),
  ],
  metadata: _metadata,
);
