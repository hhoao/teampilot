import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../catalog/catalog_mcp_policy.dart';
import '../chat/team_bus/mcp/bus_bridge_locator.dart';
import '../io/filesystem.dart';
import '../io/local_filesystem.dart';
import '../provider/config_profile_infrastructure.dart';
import '../provider/workspace_trust_provisioner.dart';
import '../cli/agent_capability_catalog.dart';
import '../storage/home_storage.dart';
import '../storage/storage_failure.dart';
import '../resource/config_plan_applier.dart';
import '../resource/prompt_hub_service.dart';
import '../../utils/logging/app_agent_logger.dart';
import '../ssh/ssh_login_hooks.dart';
import '../../repositories/app_provider_repository.dart'
    show LinkedCredentialLookup;
import 'package:teampilot/services/host/app_provider_repository_factory.dart';

/// Builds the immutable host environment for one home plane.
///
/// Production constructs this once during shell wiring and injects the same
/// value into the catalog and the runtime owner, so a second runtime with a
/// different storage never observes this plane's hooks.
AgentHostEnvironment buildAppHostEnvironment({
  required HomeStorage? storage,
  required AgentCapabilityCatalog registry,
  required CliSessionCapability Function(AgentId id) sessionCapability,
  required LinkedCredentialLookup? linkedCredentialLookup,
  AgentLogger logger = const AppAgentLogger(),
  TerminalResourceHost? terminalResources,
}) {
  return AgentHostEnvironment(
    logger: logger,
    isTransportFailure: isStorageTransportFailure,
    diskFileSystem: (fs) => fs is Filesystem ? filesystemDisk(fs) : fs,
    isSymlinkStat: (stat) => stat is FsStat && stat.isSymlink,
    localFileSystem: LocalFilesystem.new,
    isLocalFileSystem: (fs) => fs is LocalFilesystem,
    sessionMemberHome:
        ({
          required fs,
          required toolId,
          required layout,
          required workspaceId,
          required sessionId,
          memberId,
          teamId,
        }) async {
          final cap = sessionCapability(AgentId(toolId));
          final root = cap.sessionIsolatedHomeRoot(
            layout,
            AgentId(toolId),
            workspaceId: workspaceId,
            sessionId: sessionId,
            memberId: memberId,
            teamId: teamId,
          );
          if (root == null || root.trim().isEmpty) return null;
          return cap.prepareSessionIsolatedHome(fs: fs, canonicalHome: root);
        },
    promptHub:
        ({
          required AgentId cli,
          required PromptMaterializeContext ctx,
          PromptCapability? capability,
          Iterable<PromptContributionProvider>? providers,
        }) => PromptHubService(registry: registry).provisionForCli(
          cli: cli,
          ctx: ctx,
          capability: capability,
          providers: providers,
        ),
    configPlanExecutor: (fs, plan) => ConfigPlanApplier(fs).apply(plan),
    catalogCursorEntries: () => CatalogMcpPolicy.cursorAllowEntries(
      CatalogMcpPolicy.advertisedRegistry(),
    ),
    catalogClaudeAllowEntries: () => CatalogMcpPolicy.claudeAllowEntries(
      CatalogMcpPolicy.advertisedRegistry(),
    ),
    cursorProviderId: storage == null
        ? null
        : (ctx) => resolveCursorProviderId(
            ctx,
            createAppProviderRepository(
              linkedCredentialLookup: linkedCredentialLookup,
              basePath: ctx.credentialBasePath ?? ctx.paths.basePath,
              storage: storage,
            ),
          ),
    workspaceTrust: storage == null
        ? null
        : ({required toolId, required workspaceId, required directories}) =>
              WorkspaceTrustProvisioner(
                layout: RuntimeLayout(
                  teampilotRoot: storage.rootPath,
                  fs: storage.fs,
                ),
                fs: storage.fs,
                storage: storage,
                registry: registry,
              ).provisionWorkspace(
                workspaceId: workspaceId,
                directories: directories,
                tools: [toolId],
              ),
    busBridgePath: (home) =>
        home is HomeStorage && home.context.mode != StorageBackendMode.native
        ? null
        : BusBridgeLocator.resolve(),
    sshLoginContext: buildSshLoginContext,
    providerCatalog: (home) => createAppProviderRepository(
      linkedCredentialLookup: linkedCredentialLookup,
      basePath: home.rootPath,
      fs: home.fs as Filesystem,
      storage: home as HomeStorage,
    ),
    launchProviderCatalog:
        ({required storage, required basePath, required fs}) =>
            createAppProviderRepository(
              linkedCredentialLookup: linkedCredentialLookup,
              basePath: basePath,
              fs: fs as Filesystem,
              storage: storage as HomeStorage,
            ),
    profileInfrastructure: (home) => _ProfileInfrastructureAdapter(
      ConfigProfileInfrastructure(
        basePath: home.rootPath,
        layout: RuntimeLayout(
          teampilotRoot: home.rootPath,
          fs: home.fs as Filesystem,
        ),
        storage: home as HomeStorage,
      ),
    ),
    terminalResources: terminalResources,
  );
}

final class _ProfileInfrastructureAdapter
    implements AgentProfileInfrastructure {
  _ProfileInfrastructureAdapter(this._infra);

  final ConfigProfileInfrastructure _infra;

  @override
  String get flashskyaiLlmConfigFile =>
      _infra.layout.appFlashskyaiLlmConfigFile;

  @override
  Future<Map<String, Object?>> metadataWithTrustedProjects({
    required String metadataPath,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required Iterable<String> directories,
  }) => _infra.metadataWithTrustedProjects(
    metadataPath: metadataPath,
    defaultMetadata: defaultMetadata,
    defaultProjectConfig: defaultProjectConfig,
    directories: directories,
  );
}
