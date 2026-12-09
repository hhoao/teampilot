import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpAdapterRelease,
        AcpAdapterReleaseSource,
        AcpSettingsCapability,
        AgentHomeStorage,
        AgentHostEnvironment,
        AppProviderCatalog,
        CacheLayoutCapability,
        LatestVersionIo,
        PackageAcpExecutionCapability;
import 'package:teampilot_agent_codex/teampilot_agent_codex.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('Codex descriptor exposes immutable metadata and executable policy', () {
    const descriptor = CodexAgentDescriptor();
    final manifest = descriptor.manifest;

    expect(descriptor.id, const AgentId('codex'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'codex');
    expect(manifest.flavorId, 'default');
    expect(manifest.supportedAgentVersions, {'*'});
    expect(manifest.requiredPorts, {AgentCapabilitySource});
    expect(manifest.metadata.displayName, 'Codex');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_codex/assets/codex.svg',
    );
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.iconKey, 'openai');
    expect(manifest.metadata.usageColor, 0xFF10A37F);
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
      () => manifest.supportedProtocols.add(AgentProtocol.tui),
      throwsUnsupportedError,
    );
    expect(() => manifest.compatibleLaunches.clear(), throwsUnsupportedError);
    expect(() => manifest.capabilities.clear(), throwsUnsupportedError);

    final policy = descriptor.createExecutablePolicy();
    expect(policy.defaultExecutableName, 'codex');
    expect(policy.preferencesPathKey, 'codex');
    expect(policy.labelKey, 'codex.displayName');
  });

  test('Codex ACP capability opts into package execution', () {
    expect(const CodexAcpCapability(), isA<PackageAcpExecutionCapability>());
  });

  test('Codex descriptor builds the exact ordered launch catalog', () {
    const descriptor = CodexAgentDescriptor();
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
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.localPty,
      ),
      ProtocolTransportPair(
        protocol: AgentProtocol.tui,
        transport: ExecutionTransport.sshPty,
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
          .take(4)
          .map((capability) => capability.runtimeType),
      [
        StaticProtocolCapability,
        StaticProtocolCapability,
        StaticProtocolCapability,
        StaticTransportCapability,
      ],
    );
    expect(
      definition.capabilities.whereType<CodexAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<CodexTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<CodexHeadlessCapability>(),
      hasLength(1),
    );
    final cacheLayout = definition.capabilities
        .whereType<CacheLayoutCapability>()
        .single;
    expect(cacheLayout.bindings, same(codexCacheBindings));
    expect(cacheLayout.remoteDiscardPaths, ['.tmp']);
    expect(
      definition.capabilities.whereType<PackageAcpExecutionCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ProtocolCapability>().map(
        (capability) => capability.protocol,
      ),
      [AgentProtocol.acp, AgentProtocol.tui, AgentProtocol.headless],
    );
    final transports = definition.capabilities.whereType<TransportCapability>();
    expect(transports, hasLength(1));
    expect(transports.single.supportedLaunches, launches);
    expect(definition.capabilities.last, same(contributed));
    expect(source.requestedIds, [descriptor.id]);
  });

  test('Codex descriptor ignores host-contributed execution duplicates', () {
    const descriptor = CodexAgentDescriptor();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(_FakeCapabilitySource(const CodexAcpCapability())),
      defaultId: descriptor.id,
    );

    final definition = registry.require(descriptor.id);
    expect(
      definition.capabilities.whereType<CodexAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<CodexTerminalBehavior>(),
      hasLength(1),
    );
  });

  test('Codex descriptor forwards the host registry source', () async {
    final definition = const CodexAgentDescriptor().createDefinition(
      _context(_FakeHostServices(_StubReleases('2.13.0'))),
    );
    final settings = definition.capabilities
        .whereType<AcpSettingsCapability>()
        .single;
    expect(
      await settings.adapterInstaller!.latestVersionSource.latestVersion(
        const _NullIo(),
      ),
      '2.13.0',
    );
  });

  test('Codex descriptor rejects a missing capability source', () {
    const descriptor = CodexAgentDescriptor();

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

final class _FakeHostServices
    implements AgentCapabilitySource, CodexExecutionHostServices {
  _FakeHostServices(this.acpAdapterReleases);

  @override
  final AcpAdapterReleaseSource? acpAdapterReleases;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == CodexExecutionHostServices;

  @override
  AgentHostEnvironment get hostEnvironment =>
      const AgentHostEnvironment.standard();

  @override
  AgentHomeStorage? get storage => null;

  @override
  AppProviderCatalog? get providerCatalog => null;

  @override
  CodexAcpAuthSource? get codexAcpAuthSource => null;

  @override
  String Function(String cliExecutable)? get codexLocateAdapter => null;

  @override
  String Function()? get codexPathSource => null;
}

final class _StubReleases implements AcpAdapterReleaseSource {
  _StubReleases(this.version);

  final String version;

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async =>
      AcpAdapterRelease(id: registryId, version: version);
}

final class _NullIo implements LatestVersionIo {
  const _NullIo();

  @override
  Future<String?> npmView(String package) async => null;

  @override
  Future<String?> httpGetText(Uri uri) async => null;
}
