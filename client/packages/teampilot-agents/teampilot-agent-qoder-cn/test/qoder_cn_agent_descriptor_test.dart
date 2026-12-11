import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpContentRoutingCapability,
        AcpPreferenceDefaultsCapability,
        visibleAcpPreferenceDefaults;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_qoder_cn/teampilot_agent_qoder_cn.dart';

void main() {
  test('a full-access seat defaults to the bypass mode', () {
    const cap = QoderCnAcpCapability();
    expect(cap, isA<AcpPreferenceDefaultsCapability>());
    // The live `qoderclicn --acp` session/new advertises `yolo`.
    expect(cap.preferredAcpValues, {'mode': 'yolo'});
    expect(
      visibleAcpPreferenceDefaults(cap.preferredAcpValues, fullAccess: false),
      isEmpty,
      reason: 'an ask seat must keep prompting',
    );
  });
  test('Qoder CN descriptor exposes immutable metadata and policy', () {
    const descriptor = QoderCnAgentDescriptor();
    final manifest = descriptor.manifest;

    expect(descriptor.id, const AgentId('qoder-cn'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'qoder');
    expect(manifest.flavorId, 'cn');
    expect(manifest.supportedAgentVersions, {'*'});
    expect(manifest.requiredPorts, {AgentCapabilitySource});
    expect(manifest.metadata.displayName, 'Qoder CN');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_qoder_cn/assets/qoder_cn.svg',
    );
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.iconKey, 'qoder');
    expect(manifest.metadata.usageColor, 0xFF6B4EFF);
    expect(manifest.capabilities, const [
      CapabilitySpec(
        key: CapabilityKey<ProtocolCapability>(),
        cardinality: CapabilityCardinality.orderedMany,
        stage: CapabilityStage.start,
        roles: {
          ProductRole.simple,
          ProductRole.teamMember,
          ProductRole.headless,
          ProductRole.automation,
        },
      ),
      CapabilitySpec(
        key: CapabilityKey<TransportCapability>(),
        cardinality: CapabilityCardinality.exactlyOne,
        stage: CapabilityStage.start,
        roles: {
          ProductRole.simple,
          ProductRole.teamMember,
          ProductRole.headless,
          ProductRole.automation,
        },
      ),
    ]);
    expect(
      () => manifest.supportedProtocols.add(AgentProtocol.acp),
      throwsUnsupportedError,
    );
    expect(() => manifest.compatibleLaunches.clear(), throwsUnsupportedError);
    expect(() => manifest.capabilities.clear(), throwsUnsupportedError);

    final policy = descriptor.createExecutablePolicy();
    expect(policy.defaultExecutableName, 'qoderclicn');
    expect(policy.preferencesPathKey, 'qoder-cn');
    expect(policy.labelKey, 'qoder.displayNameCn');
  });

  test('Qoder CN descriptor builds the exact ordered launch catalog', () {
    const descriptor = QoderCnAgentDescriptor();
    final contributed = _FakeCapability();
    final source = _FakeCapabilitySource(contributed);
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(source),
      defaultId: descriptor.id,
    );
    final launches = {
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.sshExec,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.headless,
        transport: ExecutionTransport.localPipe,
      ),
    };

    final definition = registry.require(descriptor.id);
    expect(definition.manifest, descriptor.manifest);
    expect(descriptor.manifest.compatibleLaunches, launches);
    expect(
      definition.capabilities
          .take(3)
          .map((capability) => capability.runtimeType),
      [
        StaticProtocolCapability,
        StaticProtocolCapability,
        StaticTransportCapability,
      ],
    );
    expect(
      definition.capabilities.whereType<QoderCnAcpCapability>(),
      hasLength(1),
    );
    final acp = definition.capabilities.whereType<QoderCnAcpCapability>().single;
    expect(acp, isA<AcpContentRoutingCapability>());
    expect(
      definition.capabilities.whereType<AcpContentRoutingCapability>(),
      [acp],
    );
    expect(
      definition.capabilities.whereType<QoderCnHeadlessCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ProtocolCapability>().map(
        (capability) => capability.protocol,
      ),
      [AgentProtocol.acp, AgentProtocol.headless],
    );
    final transports = definition.capabilities.whereType<TransportCapability>();
    expect(transports, hasLength(1));
    expect(transports.single.supportedLaunches, launches);
    expect(definition.capabilities.last, same(contributed));
    expect(source.requestedIds, [descriptor.id]);
  });

  test('Qoder CN descriptor rejects a missing capability source', () {
    const descriptor = QoderCnAgentDescriptor();

    expect(
      () => AgentRegistry.fromDescriptors([
        descriptor,
      ], context: _context(_MissingCapabilitySource())),
      throwsA(isA<AgentConfigurationException>()),
    );
    expect(
      () => descriptor.createDefinition(_context(_MissingCapabilitySource())),
      throwsA(isA<AgentConfigurationException>()),
    );
  });
}

AgentBuildContext _context(AgentHostServices services) => AgentBuildContext(
  services: services,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
);

final class _FakeCapability implements AgentCapability {}

final class _FakeCapabilitySource implements AgentCapabilitySource {
  _FakeCapabilitySource(this.capability);

  final AgentCapability capability;
  final List<AgentId> requestedIds = [];

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) {
    requestedIds.add(id);
    return [capability];
  }

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
