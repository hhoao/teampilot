import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AcpCredentialSource, AgentHomeStorage, AppProviderCatalog;
import 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test(
    'Gemini descriptor exposes immutable metadata and executable policy',
    () {
      const descriptor = GeminiAgentDescriptor();
      final manifest = descriptor.manifest;

      expect(descriptor.id, const AgentId('gemini'));
      expect(identical(manifest, descriptor.manifest), isTrue);
      expect(manifest.engineId, 'gemini');
      expect(manifest.flavorId, 'default');
      expect(manifest.supportedAgentVersions, {'*'});
      expect(manifest.requiredPorts, {AgentCapabilitySource});
      expect(manifest.metadata.displayName, 'Gemini');
      expect(
        manifest.metadata.icon,
        'packages/teampilot_agent_gemini/assets/gemini.svg',
      );
      expect(manifest.metadata.usageCategory, 'cli');
      expect(manifest.metadata.iconKey, 'gemini');
      expect(manifest.metadata.usageColor, 0xFF4285F4);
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
      expect(policy.defaultExecutableName, 'gemini');
      expect(policy.preferencesPathKey, 'gemini');
      expect(policy.labelKey, 'gemini.displayName');
    },
  );

  test('Gemini descriptor builds the exact ordered launch catalog', () {
    const descriptor = GeminiAgentDescriptor();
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
    };

    final definition = registry.require(descriptor.id);
    expect(definition.manifest, descriptor.manifest);
    expect(descriptor.manifest.compatibleLaunches, launches);
    expect(
      definition.capabilities.map((capability) => capability.runtimeType),
      [
        StaticProtocolCapability,
        StaticTransportCapability,
        ...const GeminiCliTool().capabilities.map(
          (capability) => capability.runtimeType,
        ),
        _FakeCapability,
      ],
    );
    expect(
      definition.capabilities.whereType<GeminiAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<GeminiTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ProtocolCapability>().map(
        (capability) => capability.protocol,
      ),
      [AgentProtocol.acp],
    );
    final transports = definition.capabilities.whereType<TransportCapability>();
    expect(transports, hasLength(1));
    expect(transports.single.supportedLaunches, launches);
    expect(definition.capabilities.last, same(contributed));
    expect(source.requestedIds, [descriptor.id]);
  });

  test('Gemini descriptor threads the optional execution host credential', () {
    const descriptor = GeminiAgentDescriptor();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeExecutionServices(geminiCredentialSource: () => 'gemini-api-key'),
      ),
      defaultId: descriptor.id,
    );

    final acp = registry
        .require(descriptor.id)
        .capabilities
        .whereType<GeminiAcpCapability>()
        .single;
    expect(
      acp.buildEnvironment(
        sessionToolDir: '/runtime/gemini',
        workingDirectory: '/workspace',
      )['GEMINI_API_KEY'],
      'gemini-api-key',
    );
  });

  test('Gemini descriptor excludes host-contributed package duplicates', () {
    const descriptor = GeminiAgentDescriptor();
    final contributed = _FakeCapability();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeCapabilitySource([
          const GeminiAcpCapability(),
          const GeminiTerminalBehavior(),
          contributed,
        ]),
      ),
      defaultId: descriptor.id,
    );

    final capabilities = registry.require(descriptor.id).capabilities;
    expect(capabilities.whereType<GeminiAcpCapability>(), hasLength(1));
    expect(capabilities.whereType<GeminiTerminalBehavior>(), hasLength(1));
    expect(capabilities.last, same(contributed));
  });

  test('Gemini descriptor rejects a missing capability source', () {
    const descriptor = GeminiAgentDescriptor();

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
    implements AgentCapabilitySource, GeminiExecutionHostServices {
  _FakeExecutionServices({this.geminiCredentialSource});

  @override
  final AcpCredentialSource? geminiCredentialSource;

  @override
  AgentHomeStorage? get storage => null;

  @override
  AppProviderCatalog? get providerCatalog => null;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == GeminiExecutionHostServices;
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
