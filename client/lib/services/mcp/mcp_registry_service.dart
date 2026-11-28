import '../../models/mcp_registry_source.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import '../cli/cli_session_capability.dart';
import '../io/filesystem.dart';
import '../storage/app_paths.dart';
import '../storage/home_storage.dart';
import '../resource/assemblers/mcp_assembler.dart';
import '../resource/config_plan_applier.dart';
import '../resource/providers/catalog_mcp_contribution_provider.dart';
import '../resource/providers/extra_mcp_contribution_provider.dart';
import '../resource/providers/plugin_mcp_contribution_provider.dart';
import '../resource/providers/smithery_mcp_contribution_provider.dart';
import 'mcp_registry_config_service.dart';

/// Merges team MCP catalog into member CLI native MCP config files.
class McpRegistryService {
  McpRegistryService({
    required this.layout,
    required HomeStorage storage,
    McpRegistryConfigService? registryConfigService,
    AgentCapabilityCatalog? cliRegistry,
  }) : _storage = storage,
       _fs = storage.fs,
       _registryConfigService =
           registryConfigService ??
           McpRegistryConfigService(
             fs: storage.fs,
             teampilotRoot: layout.teampilotRoot,
           ),
       _cliRegistry = cliRegistry ?? AgentCatalog.instance;

  final RuntimeLayout layout;
  final Filesystem _fs;
  final HomeStorage? _storage;
  final McpRegistryConfigService _registryConfigService;
  final AgentCapabilityCatalog _cliRegistry;
  final McpAssembler _assembler = const McpAssembler();

  Future<void> writeForSession({
    required String workspaceId,
    required String teamId,
    required String sessionId,
    AgentId cli = kDefaultAgentId,
    String? memberId,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<String> projectMcpRoots = const [],
    McpRegistryAssembly? assembly,
    bool mcpAlreadyMaterialized = false,
  }) async {
    final trimmedWorkspaceId = workspaceId.trim();
    final trimmedTeamId = teamId.trim();
    final trimmedSessionId = sessionId.trim();
    if (trimmedWorkspaceId.isEmpty ||
        trimmedTeamId.isEmpty ||
        trimmedSessionId.isEmpty) {
      return;
    }

    final assembled =
        assembly ??
        await _assemble(
          cli: cli,
          snapshotPath: layout.identityMcpServersFile(trimmedTeamId),
          extraServers: extraServers,
          pluginIds: pluginIds,
        );
    final specs = assembled.result.servers;

    for (final plan in await planStaleProjectTeammateBusRemoval(
      fs: _fs,
      extraServers: extraServers,
      projectRoots: projectMcpRoots,
    )) {
      await ConfigPlanApplier(_fs).apply(plan);
    }
    if (specs.isEmpty) return;

    if (!mcpAlreadyMaterialized) {
      await _writeToTool(
        tool: cli,
        workspaceId: trimmedWorkspaceId,
        sessionId: trimmedSessionId,
        memberId: memberId,
        specs: specs,
      );
    }

    if (assembled.hasValidCatalogContribution) {
      await _mergeAppCredentials(
        tool: cli,
        workspaceId: trimmedWorkspaceId,
        sessionId: trimmedSessionId,
        memberId: memberId,
      );
    }
  }

  /// Simple mode: resolve MCP specs from catalog ids (no identities-runtime).
  Future<void> writeForSimpleSession({
    required String workspaceId,
    required String sessionId,
    required List<String> mcpServerIds,
    AgentId cli = kDefaultAgentId,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<String> projectMcpRoots = const [],
    McpRegistryAssembly? assembly,
    bool mcpAlreadyMaterialized = false,
  }) async {
    final trimmedWorkspaceId = workspaceId.trim();
    final trimmedSessionId = sessionId.trim();
    if (trimmedWorkspaceId.isEmpty || trimmedSessionId.isEmpty) {
      return;
    }

    final assembled =
        assembly ??
        await _assemble(
          cli: cli,
          mcpServerIds: mcpServerIds,
          extraServers: extraServers,
          pluginIds: pluginIds,
        );
    final specs = assembled.result.servers;

    for (final plan in await planStaleProjectTeammateBusRemoval(
      fs: _fs,
      extraServers: extraServers,
      projectRoots: projectMcpRoots,
    )) {
      await ConfigPlanApplier(_fs).apply(plan);
    }
    if (specs.isEmpty) return;

    if (!mcpAlreadyMaterialized) {
      await _writeToTool(
        tool: cli,
        workspaceId: trimmedWorkspaceId,
        sessionId: trimmedSessionId,
        specs: specs,
      );
    }

    if (assembled.hasValidCatalogContribution) {
      await _mergeAppCredentials(
        tool: cli,
        workspaceId: trimmedWorkspaceId,
        sessionId: trimmedSessionId,
      );
    }
  }

  Future<McpRegistryAssembly> assembleForTeam({
    required AgentId cli,
    required String teamId,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) => _assemble(
    cli: cli,
    snapshotPath: layout.identityMcpServersFile(teamId.trim()),
    extraServers: extraServers,
    pluginIds: pluginIds,
    installedPluginCatalog: installedPluginCatalog,
  );

  Future<McpResourceProviders> providersForTeam({
    required AgentId cli,
    required String teamId,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) => _prepareProviders(
    cli: cli,
    snapshotPath: layout.identityMcpServersFile(teamId.trim()),
    extraServers: extraServers,
    pluginIds: pluginIds,
    installedPluginCatalog: installedPluginCatalog,
  );

  Future<McpRegistryAssembly> assembleForSimple({
    required AgentId cli,
    required Iterable<String> mcpServerIds,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) => _assemble(
    cli: cli,
    mcpServerIds: mcpServerIds,
    extraServers: extraServers,
    pluginIds: pluginIds,
    installedPluginCatalog: installedPluginCatalog,
  );

  Future<McpResourceProviders> providersForSimple({
    required AgentId cli,
    required Iterable<String> mcpServerIds,
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) => _prepareProviders(
    cli: cli,
    mcpServerIds: mcpServerIds,
    extraServers: extraServers,
    pluginIds: pluginIds,
    installedPluginCatalog: installedPluginCatalog,
  );

  Future<McpRegistryAssembly> _assemble({
    required AgentId cli,
    String? snapshotPath,
    Iterable<String> mcpServerIds = const [],
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) async {
    final prepared = await _prepareProviders(
      cli: cli,
      snapshotPath: snapshotPath,
      mcpServerIds: mcpServerIds,
      extraServers: extraServers,
      pluginIds: pluginIds,
      installedPluginCatalog: installedPluginCatalog,
    );
    final result = await _assembler.assemble(
      context: McpProviderContext(cli: cli),
      providers: prepared.providers.mcp,
    );
    return McpRegistryAssembly(
      result: result,
      hasValidCatalogContribution: result.hasValidCatalogContribution,
    );
  }

  Future<McpResourceProviders> _prepareProviders({
    required AgentId cli,
    String? snapshotPath,
    Iterable<String> mcpServerIds = const [],
    Map<String, Map<String, Object?>>? extraServers,
    Iterable<String> pluginIds = const [],
    Iterable<Plugin>? installedPluginCatalog,
  }) async {
    final hasIds = mcpServerIds.any((id) => id.trim().isNotEmpty);
    final trimmedSnapshot = snapshotPath?.trim() ?? '';
    CatalogMcpContributionProvider? catalogProvider;
    if (trimmedSnapshot.isNotEmpty) {
      catalogProvider =
          await CatalogMcpContributionProvider.fromSnapshotIfPresent(
            snapshotPath: trimmedSnapshot,
            fs: _fs,
            originKind: ResourceOriginKind.team,
          );
    } else if (hasIds) {
      catalogProvider = CatalogMcpContributionProvider(
        fs: _fs,
        mcpServerIds: mcpServerIds,
        storage: _storage,
      );
    }

    final providers = <McpContributionProvider>[];
    if (catalogProvider != null) {
      final registry = await _registryConfigService.load();
      providers.add(
        SmitheryMcpContributionProvider(
          source: catalogProvider,
          apiToken: registry.byKind(McpRegistrySourceKind.smithery)?.apiToken,
        ),
      );
    }
    if (extraServers?.isNotEmpty == true) {
      providers.add(
        ExtraMcpContributionProvider(extraServerEntries: extraServers),
      );
    }

    final enabledPlugins = pluginIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (enabledPlugins.isNotEmpty) {
      providers.add(
        PluginMcpContributionProvider(
          fs: _fs,
          pluginsRoot: AppPaths.pluginsDirForTeampilotRoot(
            layout.teampilotRoot,
          ),
          catalog:
              installedPluginCatalog ??
              await InstalledPluginCatalog.load(_fs, layout.teampilotRoot),
          enabledPluginIds: enabledPlugins,
        ),
      );
    }
    return McpResourceProviders(
      providers: ResourceProviderSet(mcp: providers),
      catalogProvider: catalogProvider,
    );
  }

  Future<void> _writeToTool({
    required AgentId tool,
    required String workspaceId,
    required String sessionId,
    required List<McpServerSpec> specs,
    String? memberId,
    String? teamId,
  }) async {
    final writer = _cliRegistry.capability<McpCapability>(tool);
    if (writer == null) return;
    final configDir = _sessionConfigDir(
      tool: tool,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: memberId,
      teamId: teamId,
    );
    final plan = await writer.planConfig(
      fs: _fs,
      configDir: configDir,
      servers: specs,
    );
    await ConfigPlanApplier(_fs).apply(plan);
  }

  Future<void> _mergeAppCredentials({
    required AgentId tool,
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) async {
    final writer = _cliRegistry.capability<McpCapability>(tool);
    if (writer == null) return;
    final fallbackCli = writer is McpCredentialFallbackCapability
        ? (writer as McpCredentialFallbackCapability).agentId
        : null;
    final plan = await writer.planAppCredentials(
      fs: _fs,
      appConfigDir: layout.appToolRoot(tool.value),
      sessionConfigDir: _sessionConfigDir(
        tool: tool,
        workspaceId: workspaceId,
        sessionId: sessionId,
        memberId: memberId,
        teamId: teamId,
      ),
      fallbackAppConfigDir: fallbackCli == null
          ? null
          : layout.appToolRoot(fallbackCli.value),
    );
    if (plan != null) await ConfigPlanApplier(_fs).apply(plan);
  }

  String _sessionConfigDir({
    required AgentId tool,
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) {
    return sessionConfigDirForTool(
      tool,
      layout,
      workspaceId: workspaceId,
      sessionId: sessionId,
      memberId: memberId,
      teamId: teamId,
    );
  }
}

final class McpRegistryAssembly {
  const McpRegistryAssembly({
    required this.result,
    required this.hasValidCatalogContribution,
  });

  factory McpRegistryAssembly.empty() => McpRegistryAssembly(
    result: McpAssemblyResult(
      servers: const [],
      assembly: ResourceAssemblyResult(diagnostics: const []),
    ),
    hasValidCatalogContribution: false,
  );

  final McpAssemblyResult result;
  final bool hasValidCatalogContribution;
}

final class McpResourceProviders {
  const McpResourceProviders({
    required this.providers,
    required this.catalogProvider,
  });

  final ResourceProviderSet providers;
  final CatalogMcpContributionProvider? catalogProvider;
}
