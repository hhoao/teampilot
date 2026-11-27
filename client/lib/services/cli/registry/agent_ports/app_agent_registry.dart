import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart'
    show createAgentRegistry;
import 'package:teampilot_common/teampilot_common.dart';

import '../../../catalog/catalog_mcp_policy.dart';
import '../../../../repositories/app_provider_repository.dart';
import '../../../provider/workspace_trust_provisioner.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import '../prompt/prompt_hub_service.dart';
import '../../../storage/home_storage.dart';
import '../cli_tool_registry.dart';
import 'app_agent_ports.dart';

/// App-side owner of the production `AgentRegistry`.
///
/// This is a *second* registry alongside the legacy `CliToolRegistry`; the
/// legacy path is untouched (dual-track). Callers that need agent-owned
/// information (metadata / capabilities) go through here so the host stops
/// enumerating the built-in identities in its own implementation.
final class AppAgentRegistry {
  AppAgentRegistry();

  static final AppAgentRegistry instance = AppAgentRegistry()
    .._publishApiHooks();

  AgentRegistry? _configuredRegistry;
  final AgentRegistry _emptyRegistry = AgentRegistry.fromDefinitions(const []);
  bool _configured = false;

  AgentRegistry get registry => _configuredRegistry ?? _emptyRegistry;

  kernel.AgentRegistry? _executionRegistry;

  /// Package-owned execution capabilities (ACP/TUI/headless/transport/team),
  /// built from the generated descriptors with no host ports.
  ///
  /// Production seats resolve these from the per-revision runtime registry.
  /// Host-side callers that only need static execution configuration (launch
  /// routing, terminal behavior, team wait) read them here instead of the
  /// legacy `CliToolRegistry`. Built lazily and independently of [configure],
  /// so it is also available to tests and bootstrap-time callers.
  kernel.AgentRegistry get executionRegistry => _executionRegistry ??= () {
    final registry = createAgentRegistry(
      kernel.AgentBuildContext(
        services: const _ExecutionCapabilitySource(),
        environment: const kernel.EnvironmentRevision(
          planeId: 'app-execution-catalog',
          revision: 0,
          rootIdentity: '',
        ),
      ),
    );
    return registry;
  }();

  /// Package-owned capability for [id], or null when the agent does not
  /// declare it. See [executionRegistry] for which capabilities are covered.
  T? executionCapability<T extends AgentCapability>(AgentIdentityRef id) =>
      executionRegistry.capability<T>(id.agentId);

  Iterable<AgentCapability> executionCapabilitiesOf(AgentIdentityRef id) =>
      executionRegistry
          .tryGet(id.agentId)
          ?.capabilities
          .whereType<AgentCapability>() ??
      const [];

  /// Whether [id] can only launch over ACP (no PTY fallback).
  ///
  /// Derived from the descriptor manifest so it stays correct even when an
  /// ACP-only agent omits the legacy `CliTransportCapability`.
  bool launchesAcpOnly(AgentIdentityRef? id) {
    if (id == null) return false;
    final definition = executionRegistry.tryGet(id.agentId);
    if (definition == null) return false;
    final protocols = definition.manifest.supportedProtocols;
    return protocols.contains(kernel.AgentProtocol.acp) &&
        !protocols.contains(kernel.AgentProtocol.tui);
  }

  /// Whether [id] can launch over [transport].
  bool supportsTransport(AgentIdentityRef id, CliTransport transport) {
    final definition = executionRegistry.tryGet(id.agentId);
    if (definition == null) return false;
    final protocols = definition.manifest.supportedProtocols;
    return switch (transport) {
      CliTransport.acp => protocols.contains(kernel.AgentProtocol.acp),
      CliTransport.pty => protocols.contains(kernel.AgentProtocol.tui),
    };
  }

  /// Whether the user may choose between PTY and ACP for [id].
  bool canChooseTransport(AgentIdentityRef id) =>
      supportsTransport(id, CliTransport.pty) &&
      supportsTransport(id, CliTransport.acp);

  bool supportsNativeTeam(AgentIdentityRef id) =>
      executionCapability<TeamBehaviorCapability>(id)?.supportsNativeTeam ??
      false;

  /// Every built-in identity, in bundle order.
  ///
  /// Unlike `registry.all` this is a compile-time constant, so code paths that
  /// run before [configure] (bootstrap, storage layout, vault import) can
  /// enumerate agents without risking an empty registry.
  List<AgentId> get builtInIds => builtInAgentIds;

  /// Api-side statics that cannot import this registry get their values here.
  void _publishApiHooks() {
    runtimeLayoutDefaultTools = builtInIds
        .map((id) => id.value)
        .toList(growable: false);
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
          // New registry first; the legacy registry still owns CLIs whose session
          // lifecycle capability was only attached by `CliToolRegistry.configure`.
          final cap =
              registry.capability<CliSessionCapability>(tool) ??
              CliToolRegistry.builtIn().capability<CliSessionCapability>(
                tool,
              ) ??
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

  void configure({required HomeStorage storage}) {
    if (_configured) return;
    _publishApiHooks();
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
    final configuredRegistry = AgentRegistry.fromDefinitions(
      createAgentDefinitions(
        AgentContext(ports: AppAgentPorts.build(storage: storage)),
      ),
      defaultId: builtInDefaultAgentId,
    );
    _configuredRegistry = configuredRegistry;
    _configured = true;
  }

  /// Test seam: registers with the api test noop ports. Production always uses
  /// `configure`.
  void configureForTestWithNoopPorts() {
    if (_configured) return;
    _publishApiHooks();
    final configuredRegistry = AgentRegistry.fromDefinitions(
      createAgentDefinitions(_noopContext()),
      defaultId: builtInDefaultAgentId,
    );
    _configuredRegistry = configuredRegistry;
    _configured = true;
  }

  /// Test seam: register an explicit definition set instead of the
  /// generated set, so a test can own the full registry content.
  void configureForTestWithDefinitions(Iterable<AgentDefinition> definitions) {
    if (_configured) return;
    _publishApiHooks();
    final configuredRegistry = AgentRegistry.fromDefinitions(definitions);
    _configuredRegistry = configuredRegistry;
    _configured = true;
  }

  T? capability<T extends AgentCapability>(String agentId) =>
      registry.capability<T>(AgentId(agentId));

  AgentMetadata? metadata(String agentId) =>
      registry.tryGet(AgentId(agentId))?.metadata;
}

/// Supplies no host-owned capabilities: the execution catalog is exactly the
/// package-owned capability set, so a descriptor sees no host services and
/// builds its default package capabilities.
final class _ExecutionCapabilitySource
    implements kernel.AgentCapabilitySource, kernel.AgentHostServices {
  const _ExecutionCapabilitySource();

  @override
  bool supports(Type port) => port == kernel.AgentCapabilitySource;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];
}

// Builds a fully-populated AgentContext without touching the host. Keep in
// this file (not test-only) so the test seam does not depend on api test libs.
AgentContext _noopContext() => AgentContext(
  ports: AgentPorts(
    fileSystem: _NoopFileSystem(),
    logger: _NoopLogger(),
    storage: _NoopStorage(),
    processRunner: _NoopProcessRunner(),
    modelCatalog: _NoopModelCatalog(),
    acpRuntime: _NoopAcpRuntime(),
    hookRuntime: _NoopHookRuntime(),
    localization: _NoopLocalization(),
  ),
);

final class _NoopStorage implements AgentStorage {
  @override
  String homeDirectory() => '/tmp';

  @override
  Map<String, Object?>? readJson(String path) => null;

  @override
  void writeJson(String path, Map<String, Object?> value) {}
}

final class _NoopFileSystem implements AgentFileSystem {
  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}

final class _NoopStat implements AgentFileStat {
  const _NoopStat();

  @override
  bool get exists => false;

  @override
  bool get isFile => false;

  @override
  bool get isDirectory => false;

  @override
  int? get size => null;

  @override
  DateTime? get mtime => null;
}

final class _NoopProcessRunner implements AgentProcessRunner {
  @override
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) => (exitCode: 0, stdout: '', stderr: '');
}

final class _NoopModelCatalog implements AgentModelCatalog {
  @override
  List<Map<String, Object?>> providers(AgentId id) => const [];
}

final class _NoopAcpRuntime implements AgentAcpRuntime {
  @override
  String? locateAdapter(AgentId id) => null;
}

final class _NoopHookRuntime implements AgentHookRuntime {
  @override
  String renderGlueScript(String hookId, String event, String command) => '';
}

final class _NoopLocalization implements AgentLocalization {
  @override
  String label(String key) => key;
}

final class _NoopLogger implements AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
