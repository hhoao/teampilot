import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart'
    show createAgentRegistry;
import 'package:teampilot_common/teampilot_common.dart';

import '../cli/agent_capability_catalog.dart';
import 'agent_execution_host_services.dart';
import 'app_host_capabilities.dart';
import 'app_host_environment.dart';
import '../storage/home_storage.dart';

/// App-side owner of the production kernel `AgentRegistry`.
///
/// The registry contains package-owned capabilities from the generated
/// descriptors plus the host-owned contributions in [buildAppHostCapabilities].
final class AgentCatalog implements AgentCapabilityCatalog {
  /// A fresh catalog is empty until [configure] runs.
  AgentCatalog() : _lazyDefault = false;

  /// The app singleton lazily builds a default catalog (see [registry]).
  AgentCatalog._lazy() : _lazyDefault = true;

  static final AgentCatalog instance = AgentCatalog._lazy();

  final bool _lazyDefault;
  kernel.AgentRegistry? _configuredRegistry;
  kernel.AgentRegistry? _autoRegistry;
  final kernel.AgentRegistry _emptyRegistry =
      kernel.AgentRegistry.fromDefinitions(const []);
  bool _configured = false;
  Completer<void> _configuredSignal = Completer<void>();

  /// Completes once [configure] (or a test setup) has installed the real
  /// registry.
  ///
  /// Background work scheduled before wiring can await this instead of reading
  /// the pre-wiring registry, which builds descriptors with no host services and
  /// would silently report absent capabilities.
  Future<void> get whenConfigured =>
      _configured ? Future<void>.value() : _configuredSignal.future;

  void _markConfigured() {
    _configured = true;
    if (!_configuredSignal.isCompleted) _configuredSignal.complete();
  }

  /// The app singleton behaves like the legacy `AgentCatalog.instance`:
  /// package definitions plus host contributions built with a null storage are
  /// available before `configure` runs. An explicit [configure] still overrides
  /// it. A fresh [AgentCatalog] stays empty until configured.
  kernel.AgentRegistry get registry {
    final configured = _configuredRegistry;
    if (configured != null) return configured;
    if (!_lazyDefault) return _emptyRegistry;
    return _autoRegistry ??= _buildNoopRegistry();
  }

  kernel.AgentRegistry _buildNoopRegistry() {
    final environment = _buildEnvironment(storage: null);
    return createAgentRegistry(
      kernel.AgentBuildContext(
        services: _TestHostServices(
          buildAppHostCapabilities(
            registry: this,
            storage: null,
            environment: environment,
          ),
          environment,
        ),
        environment: const kernel.EnvironmentRevision(
          planeId: 'app-catalog-default',
          revision: 0,
          rootIdentity: '',
        ),
      ),
    );
  }

  AgentHostEnvironment _buildEnvironment({required HomeStorage? storage}) {
    return buildAppHostEnvironment(
      registry: this,
      linkedCredentialLookup: null,
      storage: storage,
      sessionCapability: (id) =>
          capability<CliSessionCapability>(id) ??
          const DefaultCliConfigLayout(),
    );
  }

  kernel.AgentRegistry? _executionRegistry;
  AgentExecutionCapabilities? _executionCapabilities;
  AgentHostEnvironment? _hostEnvironment;

  @override
  AgentHostEnvironment get hostEnvironment =>
      _hostEnvironment ??= _buildEnvironment(storage: null);

  /// Package-owned execution catalog built without host ports.
  kernel.AgentRegistry get executionRegistry => _executionRegistry ??= () {
    return createAgentRegistry(
      kernel.AgentBuildContext(
        services: const _ExecutionCapabilitySource(),
        environment: const kernel.EnvironmentRevision(
          planeId: 'app-execution-catalog',
          revision: 0,
          rootIdentity: '',
        ),
      ),
    );
  }();

  /// Narrow execution-only view injected into execution-chain services.
  @override
  AgentExecutionCapabilities get executionCapabilities =>
      _executionCapabilities ??= _AgentExecutionRegistryView(executionRegistry);

  T? executionCapability<T extends AgentCapability>(AgentId id) =>
      executionCapabilities.capability<T>(id);

  Iterable<AgentCapability> executionCapabilitiesOf(AgentId id) =>
      executionCapabilities.capabilitiesOf<AgentCapability>(id);

  List<AgentId> get builtInIds => builtInAgentIds;

  @override
  T? capability<T extends AgentCapability>(AgentId id) =>
      registry.capability<T>(id);

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      registry.capabilitiesOf<T>(id);

  @override
  kernel.AgentDefinition? tryGet(AgentId id) => registry.tryGet(id);

  @override
  kernel.AgentMetadata? metadata(AgentId id) =>
      registry.tryGet(id)?.manifest.metadata;

  @override
  Iterable<kernel.AgentDefinition> get all => registry.all;

  @override
  Iterable<kernel.AgentDefinition> get launchable => registry.launchable;

  @override
  Iterable<kernel.AgentDefinition> get nativeTeamLaunchable =>
      launchable.where((definition) => supportsNativeTeam(definition.id));

  @override
  bool launchesAcpOnly(AgentId? id) {
    if (id == null) return false;
    final definition = executionRegistry.tryGet(id);
    if (definition == null) return false;
    final protocols = definition.manifest.supportedProtocols;
    return protocols.contains(kernel.AgentProtocol.acp) &&
        !protocols.contains(kernel.AgentProtocol.tui);
  }

  @override
  bool supportsProtocol(AgentId id, kernel.AgentProtocol protocol) {
    final definition = executionRegistry.tryGet(id);
    return definition?.manifest.supportedProtocols.contains(protocol) ?? false;
  }

  @override
  bool canChooseProtocol(AgentId id) =>
      supportsProtocol(id, kernel.AgentProtocol.acp) &&
      supportsProtocol(id, kernel.AgentProtocol.tui);

  @override
  bool supportsPtyFallback(AgentId id) =>
      executionRegistry.tryGet(id)?.manifest.ptyFallback ?? true;

  @override
  bool supportsNativeTeam(AgentId id) =>
      executionCapability<TeamBehaviorCapability>(id)?.supportsNativeTeam ??
      false;

  @override
  bool supportsMemberAgentPreset(AgentId id) => memberAgentPreset(id) != null;

  @override
  MemberAgentPresetCapability? memberAgentPreset(AgentId id) =>
      capability<MemberAgentPresetCapability>(id);

  @override
  String? defaultOfficialProviderId(AgentId id) =>
      capability<ProviderCapability>(id)?.defaultOfficialProviderId;

  @override
  CliSessionCapability lifecycleFor(AgentId id) {
    final lifecycle = capability<CliSessionCapability>(id);
    if (lifecycle == null) {
      throw StateError('CLI ${id.value} must register CliSessionCapability');
    }
    return lifecycle;
  }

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
  withCapability<T extends AgentCapability>() => registry.withCapability<T>();

  @override
  Iterable<T> providersOf<T>(AgentId id) =>
      registry.capabilitiesOf<kernel.AgentCapability>(id).whereType<T>();

  void configure({
    required HomeStorage storage,
    CliBootstrap? bootstrap,
    AgentHostEnvironment? hostEnvironment,
  }) {
    // Unlike the noop test setup, a storage-backed configure is authoritative:
    // it rebuilds the registry so a test that configures storage after a noop
    // default still gets host capabilities.
    final environment = _hostEnvironment =
        hostEnvironment ?? _buildEnvironment(storage: storage);
    final services = AppAgentExecutionHostServices(
      storage: storage,
      hostEnvironment: environment,
      bootstrap: bootstrap,
      hostCapabilities: buildAppHostCapabilities(
        registry: this,
        storage: storage,
        environment: environment,
        bootstrap: bootstrap,
      ),
    );
    _configuredRegistry = createAgentRegistry(
      kernel.AgentBuildContext(
        services: services,
        environment: kernel.EnvironmentRevision(
          planeId: storage.context.target.id,
          revision: storage.generation,
          rootIdentity: storage.paths.basePath,
        ),
      ),
    );
    _markConfigured();
  }

  void configureForTestWithNoopPorts() {
    if (_configured) return;
    _configuredRegistry = _buildNoopRegistry();
    _markConfigured();
  }

  void configureForTestWithDefinitions(
    Iterable<kernel.AgentDefinition> definitions,
  ) {
    if (_configured) return;
    _configuredRegistry = kernel.AgentRegistry.fromDefinitions(definitions);
    _markConfigured();
  }

  void resetForTest() {
    _configured = false;
    _configuredSignal = Completer<void>();
    _configuredRegistry = null;
    _autoRegistry = null;
    _executionRegistry = null;
    _executionCapabilities = null;
    _hostEnvironment = null;
  }

  T? capabilityByString<T extends AgentCapability>(String agentId) =>
      capability<T>(AgentId(agentId));
}

final class _AgentExecutionRegistryView implements AgentExecutionCapabilities {
  const _AgentExecutionRegistryView(this._registry);

  final kernel.AgentRegistry _registry;

  @override
  T? capability<T extends AgentCapability>(AgentId id) =>
      _registry.capability<T>(id);

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      _registry.capabilitiesOf<T>(id);

  @override
  kernel.AgentDefinition? definition(AgentId id) => _registry.tryGet(id);

  @override
  kernel.AgentManifest? manifest(AgentId id) => _registry.tryGet(id)?.manifest;

  @override
  Iterable<kernel.AgentDefinition> get all => _registry.all;
}

final class _ExecutionCapabilitySource
    implements kernel.AgentCapabilitySource, kernel.AgentHostServices {
  const _ExecutionCapabilitySource();

  @override
  bool supports(Type port) => port == kernel.AgentCapabilitySource;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];
}

final class _TestHostServices
    implements
        kernel.AgentCapabilitySource,
        AgentExecutionEnvironmentServices,
        AgentHostEnvironmentServices,
        ClaudeExecutionHostServices,
        CodexExecutionHostServices,
        GeminiExecutionHostServices,
        GrokExecutionHostServices,
        AntigravityExecutionHostServices,
        QoderCnExecutionHostServices {
  const _TestHostServices(
    this._capabilities, [
    this._environment = const AgentHostEnvironment.standard(),
  ]);

  final Map<AgentId, List<AgentCapability>> _capabilities;
  final AgentHostEnvironment _environment;

  @override
  AgentHostEnvironment get hostEnvironment => _environment;

  @override
  bool supports(Type port) =>
      port == kernel.AgentCapabilitySource ||
      port == AgentExecutionEnvironmentServices ||
      port == AgentHostEnvironmentServices ||
      port == ClaudeExecutionHostServices ||
      port == CodexExecutionHostServices ||
      port == GeminiExecutionHostServices ||
      port == GrokExecutionHostServices ||
      port == AntigravityExecutionHostServices ||
      port == QoderCnExecutionHostServices;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) =>
      _capabilities[id] ?? const [];

  @override
  AgentHomeStorage? get storage => null;

  @override
  AppProviderCatalog? get providerCatalog => null;

  @override
  ClaudeAcpAuthSource? get claudeAcpAuthSource => null;

  @override
  String Function(String cliExecutable)? get claudeLocateAdapter => null;

  @override
  CodexAcpAuthSource? get codexAcpAuthSource => null;

  @override
  String Function(String cliExecutable)? get codexLocateAdapter => null;

  @override
  String Function()? get codexPathSource => null;

  @override
  AcpAdapterReleaseSource? get acpAdapterReleases => null;

  @override
  AcpCredentialSource? get geminiCredentialSource => null;

  @override
  AcpCredentialSource? get grokCredentialSource => null;

  @override
  AgentOAuthCredentialAuthority? get grokOAuthAuthority => null;

  @override
  String? get antigravityModel => null;

  @override
  String? get antigravityAdapterPath => null;

  @override
  AcpAdapterInstaller? get antigravityAcpInstaller => null;

  @override
  QoderCnSeedSessionAuth? get qoderCnSeedSessionAuth => null;
}
