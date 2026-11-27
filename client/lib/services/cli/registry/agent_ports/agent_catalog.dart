import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart'
    show createAgentRegistry;
import 'package:teampilot_common/teampilot_common.dart';

import '../../../../repositories/app_provider_repository.dart';
import '../../../catalog/catalog_mcp_policy.dart';
import '../../../host/agent_execution_host_services.dart';
import '../../../provider/workspace_trust_provisioner.dart';
import '../../../storage/home_storage.dart';
import '../prompt/prompt_hub_service.dart';
import 'app_agent_ports.dart';
import 'app_host_capabilities.dart';

/// Narrow capability lookup used by services and widgets.
///
/// Production resolves through [AgentCatalog]; tests can supply a mutable
/// catalog without touching the app singleton.
abstract interface class AgentCapabilityCatalog
    implements ResourceProviderLookup {
  T? capability<T extends AgentCapability>(AgentIdentityRef id);

  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentIdentityRef id);

  Iterable<T> providersOf<T>(AgentIdentityRef id);

  Iterable<kernel.AgentDefinition> withCapability<T extends AgentCapability>();

  kernel.AgentDefinition? tryGet(AgentIdentityRef id);

  kernel.AgentMetadata? metadata(AgentIdentityRef id);

  Iterable<kernel.AgentDefinition> get all;

  Iterable<kernel.AgentDefinition> get launchable;

  Iterable<kernel.AgentDefinition> get nativeTeamLaunchable;

  bool launchesAcpOnly(AgentIdentityRef? id);

  bool supportsTransport(AgentIdentityRef id, CliTransport transport);

  bool canChooseTransport(AgentIdentityRef id);

  bool supportsNativeTeam(AgentIdentityRef id);

  MemberAgentPresetStyle? memberAgentPresetStyle(AgentIdentityRef id);

  bool supportsMemberAgentPreset(AgentIdentityRef id);

  String? defaultOfficialProviderId(AgentIdentityRef id);

  CliSessionCapability lifecycleFor(AgentIdentityRef id);

  CliLaunchSecurityCapability launchSecurityFor(AgentIdentityRef id);
}

/// Kernel-definition view helpers for code migrated off `CliToolDefinition`.
extension AgentDefinitionCatalogView on kernel.AgentDefinition {
  kernel.AgentMetadata get metadata => manifest.metadata;

  bool get isLaunchSupported => manifest.compatibleLaunches.isNotEmpty;

  bool get isNativeTeamSupported =>
      capabilities.whereType<TeamBehaviorCapability>().any(
        (capability) => capability.supportsNativeTeam,
      );
}

/// App-side owner of the production kernel `AgentRegistry`.
///
/// The registry contains package-owned capabilities from the generated
/// descriptors plus the host-owned contributions in [buildAppHostCapabilities].
final class AgentCatalog implements AgentCapabilityCatalog {
  /// A fresh catalog is empty until [configure] runs.
  AgentCatalog() : _lazyDefault = false;

  /// The app singleton lazily builds a default catalog (see [registry]).
  AgentCatalog._lazy() : _lazyDefault = true;

  static final AgentCatalog instance = AgentCatalog._lazy().._publishApiHooks();

  final bool _lazyDefault;
  kernel.AgentRegistry? _configuredRegistry;
  kernel.AgentRegistry? _autoRegistry;
  final kernel.AgentRegistry _emptyRegistry = kernel.AgentRegistry.fromDefinitions(
    const [],
  );
  bool _configured = false;

  /// The app singleton behaves like the legacy `CliToolRegistry.builtIn()`:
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
    return createAgentRegistry(
      kernel.AgentBuildContext(
        services: _TestHostServices(buildAppHostCapabilities(storage: null)),
        environment: const kernel.EnvironmentRevision(
          planeId: 'app-catalog-default',
          revision: 0,
          rootIdentity: '',
        ),
      ),
    );
  }

  kernel.AgentRegistry? _executionRegistry;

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

  T? executionCapability<T extends AgentCapability>(AgentIdentityRef id) =>
      executionRegistry.capability<T>(id.agentId);

  Iterable<AgentCapability> executionCapabilitiesOf(AgentIdentityRef id) =>
      executionRegistry
          .tryGet(id.agentId)
          ?.capabilities
          .whereType<AgentCapability>() ??
      const [];

  List<AgentId> get builtInIds => builtInAgentIds;

  @override
  T? capability<T extends AgentCapability>(AgentIdentityRef id) =>
      registry.capability<T>(id.agentId);

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentIdentityRef id) =>
      registry.capabilitiesOf<T>(id.agentId);

  @override
  kernel.AgentDefinition? tryGet(AgentIdentityRef id) =>
      registry.tryGet(id.agentId);

  @override
  kernel.AgentMetadata? metadata(AgentIdentityRef id) =>
      registry.tryGet(id.agentId)?.manifest.metadata;

  @override
  Iterable<kernel.AgentDefinition> get all => registry.all;

  @override
  Iterable<kernel.AgentDefinition> get launchable => registry.launchable;

  @override
  Iterable<kernel.AgentDefinition> get nativeTeamLaunchable =>
      launchable.where((definition) => supportsNativeTeam(definition.id));

  @override
  bool launchesAcpOnly(AgentIdentityRef? id) {
    if (id == null) return false;
    final definition = executionRegistry.tryGet(id.agentId);
    if (definition == null) return false;
    final protocols = definition.manifest.supportedProtocols;
    return protocols.contains(kernel.AgentProtocol.acp) &&
        !protocols.contains(kernel.AgentProtocol.tui);
  }

  @override
  bool supportsTransport(AgentIdentityRef id, CliTransport transport) {
    final definition = executionRegistry.tryGet(id.agentId);
    if (definition == null) return false;
    final protocols = definition.manifest.supportedProtocols;
    return switch (transport) {
      CliTransport.acp => protocols.contains(kernel.AgentProtocol.acp),
      CliTransport.pty => protocols.contains(kernel.AgentProtocol.tui),
    };
  }

  @override
  bool canChooseTransport(AgentIdentityRef id) =>
      supportsTransport(id, CliTransport.pty) &&
      supportsTransport(id, CliTransport.acp);

  @override
  bool supportsNativeTeam(AgentIdentityRef id) =>
      executionCapability<TeamBehaviorCapability>(id)?.supportsNativeTeam ??
      false;

  @override
  MemberAgentPresetStyle? memberAgentPresetStyle(AgentIdentityRef id) =>
      capability<TeamBehaviorCapability>(id)?.agentPresetStyle;

  @override
  bool supportsMemberAgentPreset(AgentIdentityRef id) =>
      memberAgentPresetStyle(id) != null;

  @override
  String? defaultOfficialProviderId(AgentIdentityRef id) =>
      capability<ProviderCapability>(id)?.defaultOfficialProviderId;

  @override
  CliSessionCapability lifecycleFor(AgentIdentityRef id) =>
      capability<CliSessionCapability>(id) ?? const NoopCliSessionCapability();

  @override
  CliLaunchSecurityCapability launchSecurityFor(AgentIdentityRef id) {
    final launchSecurity = capability<CliLaunchSecurityCapability>(id);
    if (launchSecurity == null) {
      throw StateError('CLI ${id.value} must register CliLaunchSecurityCapability');
    }
    return launchSecurity;
  }

  @override
  Iterable<kernel.AgentDefinition> withCapability<T extends AgentCapability>() =>
      registry.withCapability<T>();

  @override
  Iterable<T> providersOf<T>(AgentIdentityRef id) =>
      registry.capabilitiesOf<kernel.AgentCapability>(id.agentId).whereType<T>();

  void _publishApiHooks() {
    WorkspaceCliCache.bindingLookup = (tool) =>
        registry
            .capability<CacheLayoutCapability>(AgentId(tool.value))
            ?.bindings ??
        const [];
    AgentHostHooks.catalogCursorEntries = () =>
        CatalogMcpPolicy.cursorAllowEntries(
          CatalogMcpPolicy.advertisedRegistry(),
        );
    AgentHostHooks.catalogClaudeAllowEntries = () =>
        CatalogMcpPolicy.claudeAllowEntries(
          CatalogMcpPolicy.advertisedRegistry(),
        );
    AgentHostHooks.promptHub =
        ({
          required AgentId cli,
          required PromptMaterializeContext ctx,
          PromptCapability? capability,
          Iterable<PromptContributionProvider>? providers,
        }) => const PromptHubService().provisionForCli(
          cli: cli,
          ctx: ctx,
          capability: capability,
          providers: providers,
        );
    AgentHostHooks.sessionMemberHome =
        ({
          required fs,
          required toolId,
          required layout,
          required workspaceId,
          required sessionId,
          memberId,
          teamId,
        }) async {
          final tool = AgentId(toolId);
          final cap =
              registry.capability<CliSessionCapability>(tool) ??
              const DefaultCliConfigLayout();
          final root = cap.sessionIsolatedHomeRoot(
            layout,
            tool,
            workspaceId: workspaceId,
            sessionId: sessionId,
            memberId: memberId,
            teamId: teamId,
          );
          if (root == null || root.trim().isEmpty) return null;
          return cap.prepareSessionIsolatedHome(fs: fs, canonicalHome: root);
        };
  }

  void configure({required HomeStorage storage, CliBootstrap? bootstrap}) {
    // Unlike the noop test setup, a storage-backed configure is authoritative:
    // it re-installs host hooks and rebuilds the registry so a test that
    // configures storage after a noop default still gets host capabilities.
    _publishApiHooks();
    AppAgentPorts.installCatalogHost(storage);
    AgentHostHooks.workspaceTrust =
        ({required toolId, required workspaceId, required directories}) =>
            WorkspaceTrustProvisioner(
              layout: RuntimeLayout(
                teampilotRoot: storage.rootPath,
                fs: storage.fs,
              ),
              fs: storage.fs,
              storage: storage,
            ).provisionWorkspace(
              workspaceId: workspaceId,
              directories: directories,
              tools: [toolId],
            );
    AgentHostHooks.cursorProviderId = (ctx) => resolveCursorProviderId(
      ctx,
      AppProviderRepository(
        basePath: ctx.credentialBasePath ?? ctx.paths.basePath,
        storage: storage,
      ),
    );
    final services = AppAgentExecutionHostServices(
      storage: storage,
      bootstrap: bootstrap,
      hostCapabilities: buildAppHostCapabilities(
        storage: storage,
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
    _configured = true;
  }

  void configureForTestWithNoopPorts() {
    if (_configured) return;
    _publishApiHooks();
    _configuredRegistry = _buildNoopRegistry();
    _configured = true;
  }

  void configureForTestWithDefinitions(
    Iterable<kernel.AgentDefinition> definitions,
  ) {
    if (_configured) return;
    _publishApiHooks();
    _configuredRegistry = kernel.AgentRegistry.fromDefinitions(definitions);
    _configured = true;
  }

  void resetForTest() {
    _configured = false;
    _configuredRegistry = null;
    _autoRegistry = null;
  }

  T? capabilityByString<T extends AgentCapability>(String agentId) =>
      capability<T>(AgentId(agentId));
}

/// Widget-tree override for the capability catalog.
final class AgentCatalogScope extends InheritedWidget {
  const AgentCatalogScope({
    super.key,
    required this.registry,
    required super.child,
  });

  final AgentCapabilityCatalog registry;

  static AgentCapabilityCatalog of(BuildContext context) =>
      maybeOf(context) ?? AgentCatalog.instance;

  static AgentCapabilityCatalog? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentCatalogScope>()?.registry;

  @override
  bool updateShouldNotify(AgentCatalogScope oldWidget) =>
      oldWidget.registry != registry;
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
        ClaudeExecutionHostServices,
        CodexExecutionHostServices,
        GeminiExecutionHostServices,
        GrokExecutionHostServices,
        AntigravityExecutionHostServices,
        QoderCnExecutionHostServices {
  const _TestHostServices(this._capabilities);

  final Map<AgentId, List<AgentCapability>> _capabilities;

  @override
  bool supports(Type port) =>
      port == kernel.AgentCapabilitySource ||
      port == AgentExecutionEnvironmentServices ||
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