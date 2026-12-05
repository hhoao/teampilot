import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AgentExecutionEnvironmentServices,
        AgentHomeStorage,
        AppProviderCatalog,
        PackageAcpExecutionCapability;
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test(
    'CodeBuddy descriptor exposes immutable metadata and executable policy',
    () {
      const descriptor = CodebuddyAgentDescriptor();
      final manifest = descriptor.manifest;

      expect(descriptor.id, const AgentId('codebuddy'));
      expect(identical(manifest, descriptor.manifest), isTrue);
      expect(manifest.engineId, 'codebuddy');
      expect(manifest.flavorId, 'default');
      expect(manifest.supportedAgentVersions, {'*'});
      expect(manifest.requiredPorts, {AgentCapabilitySource});
      expect(manifest.metadata.displayName, 'CodeBuddy');
      expect(
        manifest.metadata.icon,
        'packages/teampilot_agent_codebuddy/assets/codebuddy.svg',
      );
      expect(manifest.metadata.usageCategory, 'cli');
      expect(manifest.metadata.iconKey, 'codebuddy');
      expect(manifest.metadata.usageColor, 0xFF1E6FFF);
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
      expect(policy.defaultExecutableName, 'codebuddy');
      expect(policy.preferencesPathKey, 'codebuddy');
      expect(policy.labelKey, 'codebuddy.displayName');
    },
  );

  test('CodeBuddy descriptor builds the exact ordered launch catalog', () {
    const descriptor = CodebuddyAgentDescriptor();
    final contributed = _FakeCapability();
    final source = _FakeCapabilitySource([contributed]);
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
      definition.capabilities.whereType<CodebuddyAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<PackageAcpExecutionCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<CodebuddyTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<CodebuddyHeadlessCapability>(),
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

  test(
    'CodeBuddy descriptor ignores host-contributed execution duplicates',
    () {
      const descriptor = CodebuddyAgentDescriptor();
      final registry = AgentRegistry.fromDescriptors(
        [descriptor],
        context: _context(
          _FakeCapabilitySource(const [
            CodebuddyAcpCapability(),
            CodebuddyTerminalBehavior(),
            CodebuddyHeadlessCapability(),
          ]),
        ),
        defaultId: descriptor.id,
      );

      final definition = registry.require(descriptor.id);
      expect(
        definition.capabilities.whereType<CodebuddyAcpCapability>(),
        hasLength(1),
      );
      expect(
        definition.capabilities.whereType<CodebuddyTerminalBehavior>(),
        hasLength(1),
      );
      expect(
        definition.capabilities.whereType<CodebuddyHeadlessCapability>(),
        hasLength(1),
      );
    },
  );

  test('CodeBuddy descriptor threads host storage and provider catalog', () {
    const descriptor = CodebuddyAgentDescriptor();
    final storage = _FakeAgentHomeStorage();
    final providerCatalog = _FakeAppProviderCatalog();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeExecutionServices(
          storage: storage,
          providerCatalog: providerCatalog,
        ),
      ),
      defaultId: descriptor.id,
    );

    final headless = registry
        .require(descriptor.id)
        .capabilities
        .whereType<CodebuddyHeadlessCapability>()
        .single;
    expect(headless.storage, same(storage));
    expect(headless.providerCatalog, same(providerCatalog));
  });

  test('CodeBuddy descriptor rejects a missing capability source', () {
    const descriptor = CodebuddyAgentDescriptor();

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
  _FakeCapabilitySource(this.capabilities);

  final List<AgentCapability> capabilities;
  final List<AgentId> requestedIds = [];

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) {
    requestedIds.add(id);
    return capabilities;
  }

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _FakeExecutionServices extends Fake
    implements AgentCapabilitySource, AgentExecutionEnvironmentServices {
  _FakeExecutionServices({this.storage, this.providerCatalog});

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource ||
      port == AgentExecutionEnvironmentServices;
}

final class _FakeAgentHomeStorage extends Fake implements AgentHomeStorage {}

final class _FakeAppProviderCatalog extends Fake
    implements AppProviderCatalog {}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
