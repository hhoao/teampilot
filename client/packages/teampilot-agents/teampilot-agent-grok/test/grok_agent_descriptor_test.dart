import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpCredentialSource,
        AgentHomeStorage,
        AgentOAuthCredentialAuthority,
        AppProviderCatalog;
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('Grok descriptor exposes immutable metadata and executable policy', () {
    const descriptor = GrokAgentDescriptor();
    final manifest = descriptor.manifest;

    expect(descriptor.id, const AgentId('grok'));
    expect(identical(manifest, descriptor.manifest), isTrue);
    expect(manifest.engineId, 'grok');
    expect(manifest.flavorId, 'default');
    expect(manifest.supportedAgentVersions, {'*'});
    expect(manifest.requiredPorts, {AgentCapabilitySource});
    expect(manifest.metadata.displayName, 'Grok');
    expect(
      manifest.metadata.icon,
      'packages/teampilot_agent_grok/assets/grok.svg',
    );
    expect(manifest.metadata.usageCategory, 'cli');
    expect(manifest.metadata.iconKey, 'grok');
    expect(manifest.metadata.usageColor, 0xFF111111);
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
    expect(policy.defaultExecutableName, 'grok');
    expect(policy.preferencesPathKey, 'grok');
    expect(policy.labelKey, 'grok.displayName');
  });

  test('Grok descriptor builds the exact ordered launch catalog', () {
    const descriptor = GrokAgentDescriptor();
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
        ...GrokCliTool().capabilities.map(
          (capability) => capability.runtimeType,
        ),
        _FakeCapability,
      ],
    );
    expect(
      definition.capabilities.whereType<GrokAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<GrokHeadlessCapability>(),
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

  test('Grok descriptor threads optional execution host services', () {
    const descriptor = GrokAgentDescriptor();
    final storage = _FakeAgentHomeStorage();
    final providerCatalog = _FakeAppProviderCatalog();
    final authority = _FakeAgentOAuthCredentialAuthority();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeExecutionServices(
          storage: storage,
          providerCatalog: providerCatalog,
          grokCredentialSource: () => 'xai-api-key',
          authority: authority,
        ),
      ),
      defaultId: descriptor.id,
    );

    final capabilities = registry.require(descriptor.id).capabilities;
    final headless = capabilities.whereType<GrokHeadlessCapability>().single;
    final acp = capabilities.whereType<GrokAcpCapability>().single;
    expect(headless.storage, same(storage));
    expect(headless.providerCatalog, same(providerCatalog));
    expect(headless.authority, same(authority));
    expect(
      acp.buildEnvironment(
        sessionToolDir: '/runtime/grok',
        workingDirectory: '/workspace',
      )['XAI_API_KEY'],
      'xai-api-key',
    );
  });

  test('Grok descriptor excludes host-contributed package duplicates', () {
    const descriptor = GrokAgentDescriptor();
    final contributed = _FakeCapability();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeCapabilitySource([
          const GrokAcpCapability(),
          const GrokHeadlessCapability(),
          contributed,
        ]),
      ),
      defaultId: descriptor.id,
    );

    final capabilities = registry.require(descriptor.id).capabilities;
    expect(capabilities.whereType<GrokAcpCapability>(), hasLength(1));
    expect(capabilities.whereType<GrokHeadlessCapability>(), hasLength(1));
    expect(capabilities.last, same(contributed));
  });

  test('Grok descriptor rejects a missing capability source', () {
    const descriptor = GrokAgentDescriptor();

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
    implements AgentCapabilitySource, GrokExecutionHostServices {
  _FakeExecutionServices({
    this.storage,
    this.providerCatalog,
    this.grokCredentialSource,
    this.authority,
  });

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  @override
  final AcpCredentialSource? grokCredentialSource;

  final AgentOAuthCredentialAuthority? authority;

  @override
  AgentOAuthCredentialAuthority? get grokOAuthAuthority => authority;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == GrokExecutionHostServices;
}

final class _FakeAgentHomeStorage extends Fake implements AgentHomeStorage {}

final class _FakeAppProviderCatalog extends Fake
    implements AppProviderCatalog {}

final class _FakeAgentOAuthCredentialAuthority extends Fake
    implements AgentOAuthCredentialAuthority {}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
