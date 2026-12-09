import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpAdapterRelease,
        AcpAdapterReleaseSource,
        AcpSettingsCapability,
        AgentHomeStorage,
        AgentHostEnvironment,
        AppProviderCatalog,
        LatestVersionIo;
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('Claude descriptor builds a complete launch catalog', () {
    const descriptor = ClaudeAgentDescriptor();
    final contributed = _FakeCapability();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(_FakeCapabilitySource(contributed)),
      defaultId: const AgentId('claude'),
    );

    final definition = registry.require(const AgentId('claude'));
    expect(definition.manifest, descriptor.manifest);
    expect(
      definition.capabilities.whereType<ProtocolCapability>().map(
        (c) => c.protocol,
      ),
      containsAll([
        AgentProtocol.acp,
        AgentProtocol.tui,
        AgentProtocol.headless,
      ]),
    );
    expect(
      definition.capabilities.whereType<TransportCapability>(),
      hasLength(1),
    );
    expect(definition.capabilities, contains(contributed));
    expect(
      definition.capabilities.whereType<ClaudeAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeHeadlessCapability>(),
      hasLength(1),
    );
    expect(descriptor.createExecutablePolicy().defaultExecutableName, 'claude');
  });

  test('Claude descriptor ignores host-contributed execution duplicates', () {
    const descriptor = ClaudeAgentDescriptor();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(_FakeCapabilitySource(const ClaudeAcpCapability())),
      defaultId: descriptor.id,
    );

    final definition = registry.require(descriptor.id);
    expect(
      definition.capabilities.whereType<ClaudeAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeHeadlessCapability>(),
      hasLength(1),
    );
  });

  test('Claude descriptor forwards the host registry source', () async {
    final definition = const ClaudeAgentDescriptor().createDefinition(
      _context(_FakeHostServices(_StubReleases('9.9.9'))),
    );
    final settings = definition.capabilities
        .whereType<AcpSettingsCapability>()
        .single;
    expect(
      await settings.adapterInstaller!.latestVersionSource.latestVersion(
        const _NullIo(),
      ),
      '9.9.9',
    );
  });

  test('Claude descriptor fails closed without its host capability source', () {
    expect(
      () => const ClaudeAgentDescriptor().createDefinition(
        _context(_MissingCapabilitySource()),
      ),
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
  const _FakeCapabilitySource(this.capability);

  final AgentCapability capability;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => [capability];

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}

final class _FakeHostServices
    implements AgentCapabilitySource, ClaudeExecutionHostServices {
  _FakeHostServices(this.acpAdapterReleases);

  @override
  final AcpAdapterReleaseSource? acpAdapterReleases;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) =>
      port == AgentCapabilitySource || port == ClaudeExecutionHostServices;

  @override
  AgentHostEnvironment get hostEnvironment =>
      const AgentHostEnvironment.standard();

  @override
  AgentHomeStorage? get storage => null;

  @override
  AppProviderCatalog? get providerCatalog => null;

  @override
  ClaudeAcpAuthSource? get claudeAcpAuthSource => null;

  @override
  String Function(String cliExecutable)? get claudeLocateAdapter => null;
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
