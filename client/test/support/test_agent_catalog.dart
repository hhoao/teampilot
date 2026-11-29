import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/host/app_host_capabilities.dart';
import 'package:teampilot/services/host/app_host_environment.dart';
import 'package:teampilot/services/host/agent_execution_host_services.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart'
    show createAgentRegistry;
import 'package:teampilot_common/teampilot_common.dart';

/// Legacy `TestCliTool` shape used only by test fakes. It is exactly the
/// package-facing [CliToolDefinition] interface, so package `*AgentId` objects
/// and hand-written fakes are interchangeable.
typedef TestCliTool = CliToolDefinition;

/// Mutable catalog for tests that need to inject explicit capabilities.
final class TestAgentCatalog
    implements AgentCapabilityCatalog, AgentExecutionCapabilities {
  final Map<AgentId, TestCliTool> _tools = {};

  @override
  AgentHostEnvironment hostEnvironment = const AgentHostEnvironment.standard();

  @override
  AgentExecutionCapabilities get executionCapabilities => this;

  void register(TestCliTool tool) {
    _tools[tool.id] = tool;
    _cachedRegistry = null;
  }

  void registerCapabilities(
    AgentId id,
    Iterable<AgentCapability> capabilities, {
    bool launchSupported = true,
  }) => register(
    _CapabilityTool(id, capabilities.toList(growable: false), launchSupported),
  );

  kernel.AgentRegistry? _cachedRegistry;

  kernel.AgentRegistry get _registry =>
      _cachedRegistry ??= kernel.AgentRegistry.fromDefinitions([
        for (final tool in _tools.values) _definitionFor(tool),
      ]);

  kernel.AgentDefinition _definitionFor(TestCliTool tool) {
    final launches = tool.isLaunchSupported
        ? {
            const kernel.ProtocolTransportPair(
              protocol: kernel.AgentProtocol.acp,
              transport: kernel.ExecutionTransport.localPipe,
            ),
          }
        : const <kernel.ProtocolTransportPair>{};
    final capabilities = <kernel.AgentCapability>[
      ...tool.capabilities,
      // The kernel registry requires protocol/transport capabilities to match
      // the manifest for every launchable definition.
      if (tool.isLaunchSupported) ...[
        const kernel.StaticProtocolCapability(kernel.AgentProtocol.acp),
        kernel.StaticTransportCapability(launches),
      ],
    ];
    return _TestCatalogDefinition(
      id: tool.id,
      capabilities: capabilities,
      manifest: kernel.AgentManifest(
        engineId: tool.id.value,
        flavorId: 'test',
        supportedAgentVersions: const {'*'},
        supportedProtocols: tool.isLaunchSupported
            ? const {kernel.AgentProtocol.acp}
            : const {},
        supportedTransports: tool.isLaunchSupported
            ? const {kernel.ExecutionTransport.localPipe}
            : const {},
        compatibleLaunches: launches,
        requiredPorts: const {},
        capabilities: const [],
        metadata: kernel.AgentMetadata(
          displayName: tool.id.value,
          icon: '',
          usageCategory: 'cli',
        ),
      ),
    );
  }

  @override
  kernel.AgentDefinition? definition(AgentId id) => _registry.tryGet(id);

  @override
  kernel.AgentManifest? manifest(AgentId id) => _registry.tryGet(id)?.manifest;

  @override
  T? capability<T extends AgentCapability>(AgentId id) =>
      _registry.capability<T>(id);

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      _registry.capabilitiesOf<T>(id);

  @override
  kernel.AgentDefinition? tryGet(AgentId id) => _registry.tryGet(id);

  @override
  kernel.AgentMetadata? metadata(AgentId id) =>
      _registry.tryGet(id)?.manifest.metadata;

  @override
  Iterable<kernel.AgentDefinition> get all => _registry.all;

  @override
  Iterable<kernel.AgentDefinition> get launchable => _registry.launchable;

  @override
  Iterable<kernel.AgentDefinition> get nativeTeamLaunchable =>
      launchable.where((definition) => supportsNativeTeam(definition.id));

  @override
  bool launchesAcpOnly(AgentId? id) {
    if (id == null) return false;
    final protocols = _protocolsFor(id);
    return protocols.contains(kernel.AgentProtocol.acp) &&
        !protocols.contains(kernel.AgentProtocol.tui);
  }

  @override
  bool supportsProtocol(AgentId id, kernel.AgentProtocol protocol) =>
      _protocolsFor(id).contains(protocol);

  @override
  bool canChooseProtocol(AgentId id) =>
      supportsProtocol(id, kernel.AgentProtocol.acp) &&
      supportsProtocol(id, kernel.AgentProtocol.tui);

  @override
  bool supportsPtyFallback(AgentId id) =>
      AgentCatalog.instance.executionRegistry
          .tryGet(id)
          ?.manifest
          .ptyFallback ??
      _registry.tryGet(id)?.manifest.ptyFallback ??
      true;

  Set<kernel.AgentProtocol> _protocolsFor(AgentId id) {
    final real = AgentCatalog.instance.executionRegistry.tryGet(id);
    if (real != null) return real.manifest.supportedProtocols;
    return _registry.tryGet(id)?.manifest.supportedProtocols ?? const {};
  }

  @override
  bool supportsNativeTeam(AgentId id) =>
      capability<TeamBehaviorCapability>(id)?.supportsNativeTeam ?? false;

  @override
  bool supportsMemberAgentPreset(AgentId id) => memberAgentPreset(id) != null;

  @override
  MemberAgentPresetCapability? memberAgentPreset(AgentId id) =>
      capability<MemberAgentPresetCapability>(id);

  @override
  String? defaultOfficialProviderId(AgentId id) =>
      capability<ProviderCapability>(id)?.defaultOfficialProviderId;

  @override
  CliSessionCapability lifecycleFor(AgentId id) =>
      capability<CliSessionCapability>(id) ?? const NoopCliSessionCapability();

  @override
  CliLaunchSecurityCapability launchSecurityFor(AgentId id) {
    final launchSecurity = capability<CliLaunchSecurityCapability>(id);
    if (launchSecurity == null) {
      throw StateError(
        'CLI ${id.value} must register CliLaunchSecurityCapability',
      );
    }
    return launchSecurity;
  }

  @override
  Iterable<kernel.AgentDefinition>
  withCapability<T extends AgentCapability>() => _registry.withCapability<T>();

  @override
  Iterable<T> providersOf<T>(AgentId id) =>
      _registry.capabilitiesOf<kernel.AgentCapability>(id).whereType<T>();
}

final class _TestCatalogDefinition implements kernel.AgentDefinition {
  _TestCatalogDefinition({
    required this.id,
    required this.manifest,
    required List<kernel.AgentCapability> capabilities,
  }) : capabilities = List.unmodifiable(capabilities);

  @override
  final AgentId id;

  @override
  final kernel.AgentManifest manifest;

  @override
  final List<kernel.AgentCapability> capabilities;
}

final class _CapabilityTool implements TestCliTool {
  const _CapabilityTool(this.id, this.capabilities, this.isLaunchSupported);

  @override
  final AgentId id;

  @override
  final List<AgentCapability> capabilities;

  @override
  final bool isLaunchSupported;
}

/// Minimal kernel manifest for tests that need to satisfy
/// [kernel.AgentDefinition] without a full package descriptor.
kernel.AgentManifest testKernelManifest(String engineId) =>
    kernel.AgentManifest(
      engineId: engineId,
      flavorId: 'test',
      supportedAgentVersions: const {'*'},
      supportedProtocols: const {kernel.AgentProtocol.acp},
      supportedTransports: const {kernel.ExecutionTransport.localPipe},
      compatibleLaunches: {
        const kernel.ProtocolTransportPair(
          protocol: kernel.AgentProtocol.acp,
          transport: kernel.ExecutionTransport.localPipe,
        ),
      },
      requiredPorts: const {},
      capabilities: const [],
      metadata: kernel.AgentMetadata(
        displayName: engineId,
        icon: '',
        usageCategory: 'cli',
      ),
    );

/// Wraps a package-facing [CliToolDefinition] as a kernel
/// [kernel.AgentDefinition] so launch-assembler unit tests can keep using the
/// package-built capability sets without a full build context.
kernel.AgentDefinition kernelDefinitionOf(CliToolDefinition tool) =>
    _CliToolKernelAdapter(tool);

final class _CliToolKernelAdapter implements kernel.AgentDefinition {
  _CliToolKernelAdapter(this._tool);

  final CliToolDefinition _tool;

  @override
  AgentId get id => _tool.id;

  @override
  kernel.AgentManifest get manifest => testKernelManifest(_tool.id.value);

  @override
  List<kernel.AgentCapability> get capabilities =>
      _tool.capabilities.cast<kernel.AgentCapability>().toList(growable: false);
}

/// Mirrors the deleted legacy `registerBuiltInCliTools` for tests that need
/// the full built-in capability set on an injectable catalog.
void registerBuiltInCliTools(
  TestAgentCatalog registry, {
  CliBootstrap? bootstrap,
  HomeStorage? storage,
}) {
  final resolvedStorage =
      storage ??
      (bootstrap?.storage is HomeStorage
          ? bootstrap!.storage as HomeStorage
          : null);
  final hostEnvironment = resolvedStorage == null
      ? const AgentHostEnvironment.standard()
      : buildAppHostEnvironment(
          registry: registry,
          linkedCredentialLookup: null,
          storage: resolvedStorage,
          sessionCapability: (id) =>
              registry.capability<CliSessionCapability>(id) ??
              const DefaultCliConfigLayout(),
        );
  registry.hostEnvironment = hostEnvironment;
  final host = buildAppHostCapabilities(
    registry: registry,
    storage: resolvedStorage,
    environment: hostEnvironment,
    bootstrap: bootstrap,
  );
  // Mirror the production `AgentCatalog.configure`: with a storage the package
  // definitions are built through the host-aware execution services so
  // bootstrap entries (ACP auth sources, provider catalogs, …) are wired in.
  // Without one, fall back to the port-free execution catalog plus host caps.
  final packageRegistry = resolvedStorage == null
      ? AgentCatalog.instance.executionRegistry
      : createAgentRegistry(
          kernel.AgentBuildContext(
            services: AppAgentExecutionHostServices(
              storage: resolvedStorage,
              hostEnvironment: hostEnvironment,
              bootstrap: bootstrap,
              hostCapabilities: host,
            ),
            environment: const kernel.EnvironmentRevision(
              planeId: 'test-built-in-catalog',
              revision: 0,
              rootIdentity: '',
            ),
          ),
        );
  for (final id in AgentCatalog.instance.builtInIds) {
    final definition = packageRegistry.tryGet(id);
    final packageCapabilities =
        definition?.capabilities.whereType<AgentCapability>() ??
        const <AgentCapability>[];
    registry.registerCapabilities(id, [
      ...packageCapabilities,
      if (resolvedStorage == null) ...?host[id],
    ]);
  }
}
