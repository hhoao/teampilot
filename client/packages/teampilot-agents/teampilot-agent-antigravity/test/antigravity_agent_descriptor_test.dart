import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpAdapterInstaller,
        AgentHomeStorage,
        AppProviderCatalog,
        FixedLatestVersionSource,
        LatestVersionSource;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('Antigravity descriptor exposes immutable metadata and policy', () {
    const descriptor = AntigravityAgentDescriptor();
    final manifest = descriptor.manifest;

    expect(descriptor.id, const AgentId('antigravity'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'antigravity');
    expect(manifest.flavorId, 'default');
    expect(manifest.supportedAgentVersions, {'*'});
    expect(manifest.requiredPorts, {AgentCapabilitySource});
    expect(manifest.metadata.displayName, 'Antigravity');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_antigravity/assets/antigravity.svg',
    );
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.iconKey, 'gemini');
    expect(manifest.metadata.usageColor, 0xFF34A853);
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
    expect(policy.defaultExecutableName, 'agy');
    expect(policy.preferencesPathKey, 'cli.antigravity.path');
    expect(policy.labelKey, 'antigravity.displayName');
  });

  test('Antigravity descriptor builds the exact ordered launch catalog', () {
    const descriptor = AntigravityAgentDescriptor();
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
      definition.capabilities.map((capability) => capability.runtimeType),
      [
        StaticProtocolCapability,
        StaticProtocolCapability,
        StaticTransportCapability,
        ...const AntigravityCliTool().capabilities.map(
          (capability) => capability.runtimeType,
        ),
        _FakeCapability,
      ],
    );
    expect(
      definition.capabilities.whereType<AntigravityAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<AntigravityHeadlessCapability>(),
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
    'Antigravity descriptor threads optional execution host ACP settings',
    () {
      const descriptor = AntigravityAgentDescriptor();
      final registry = AgentRegistry.fromDescriptors(
        [descriptor],
        context: _context(
          _FakeExecutionServices(
            antigravityModel: 'gemini-test-model',
            antigravityAdapterPath: '/opt/agy_acp_server.par',
            antigravityAcpInstaller: _FakeAcpAdapterInstaller(),
          ),
        ),
        defaultId: descriptor.id,
      );

      final acp = registry
          .require(descriptor.id)
          .capabilities
          .whereType<AntigravityAcpCapability>()
          .single;
      expect(acp.agentExecutable('agy'), '/opt/agy_acp_server.par');
      expect(acp.model, 'gemini-test-model');
      expect(
        acp.buildEnvironment(
          sessionToolDir: '/runtime/antigravity',
          workingDirectory: '/workspace',
        )['AGY_ACP_DEFAULT_MODEL'],
        'gemini-test-model',
      );
    },
  );

  test(
    'Antigravity descriptor excludes host-contributed package duplicates',
    () {
      const descriptor = AntigravityAgentDescriptor();
      final contributed = _FakeCapability();
      final registry = AgentRegistry.fromDescriptors(
        [descriptor],
        context: _context(
          _FakeCapabilitySource([
            const AntigravityAcpCapability(),
            const AntigravityHeadlessCapability(),
            contributed,
          ]),
        ),
        defaultId: descriptor.id,
      );

      final capabilities = registry.require(descriptor.id).capabilities;
      expect(capabilities.whereType<AntigravityAcpCapability>(), hasLength(1));
      expect(
        capabilities.whereType<AntigravityHeadlessCapability>(),
        hasLength(1),
      );
      expect(capabilities.last, same(contributed));
    },
  );

  test('Antigravity descriptor rejects a missing capability source', () {
    const descriptor = AntigravityAgentDescriptor();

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
  _FakeCapabilitySource(this._capabilities);

  final List<AgentCapability> _capabilities;
  final List<AgentId> requestedIds = [];

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) {
    requestedIds.add(id);
    return _capabilities;
  }

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _FakeExecutionServices extends Fake
    implements AgentCapabilitySource, AntigravityExecutionHostServices {
  _FakeExecutionServices({
    this.antigravityModel,
    this.antigravityAdapterPath,
    this.antigravityAcpInstaller,
  });

  @override
  final String? antigravityModel;

  @override
  final String? antigravityAdapterPath;

  @override
  final AcpAdapterInstaller? antigravityAcpInstaller;

  @override
  AgentHomeStorage? get storage => null;

  @override
  AppProviderCatalog? get providerCatalog => null;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == AntigravityExecutionHostServices;
}

final class _FakeAcpAdapterInstaller extends Fake
    implements AcpAdapterInstaller {
  @override
  LatestVersionSource get latestVersionSource =>
      const FixedLatestVersionSource('1');
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
