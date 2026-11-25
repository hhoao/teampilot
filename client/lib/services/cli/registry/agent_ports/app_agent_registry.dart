import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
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
        CatalogMcpPolicy.cursorAllowEntries(CatalogMcpPolicy.advertisedRegistry());
    AgentHostHooks.catalogClaudeAllowEntries = () =>
        CatalogMcpPolicy.claudeAllowEntries(CatalogMcpPolicy.advertisedRegistry());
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
    AgentHostHooks.sessionMemberHome = ({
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
          CliToolRegistry.builtIn().capability<CliSessionCapability>(tool) ??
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
    AgentHostHooks.workspaceTrust = ({
      required toolId,
      required workspaceId,
      required directories,
    }) => WorkspaceTrustProvisioner(
      layout: RuntimeLayout(teampilotRoot: storage.rootPath, fs: storage.fs),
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
