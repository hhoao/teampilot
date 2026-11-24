import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../io/filesystem.dart';
import '../../../provider/cross_machine_credential_bridge.dart';
import '../../../provider/provider_catalog_access.dart';
import '../../../provider/workspace_trust_provisioner.dart';
import '../../../resource/providers/bus_awareness_hook_contribution_provider.dart';
import '../../../resource/providers/endpoint_hook_contribution_provider.dart';
import '../../../resource/providers/runtime_event_hook_contribution_provider.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/cli_session_capability.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/cli_tool_registry.dart';
import '../../registry/config_profile/config_profile_context.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

/// Live `cursor-agent models` catalog (cached per provider account).
final class CursorAgentCatalogSource implements ModelCatalogSource {
  const CursorAgentCatalogSource(this._modelsService);

  final CursorAgentModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => _modelsService?.modelIdsFor(providerId: providerId) ?? const [];
}

/// Host side of the Cursor provider: live import/catalog, credential actions,
/// workspace trust and session-home materialization.
final class CursorProviderHost extends CursorProviderCapability
    implements SessionHomeMaterializer {
  CursorProviderHost({
    CursorAgentModelsService? modelsService,
    CursorProviderCredentialsService? credentials,
    this.storage,
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final CursorAgentModelsService? _modelsService;
  final CursorProviderCredentialsService? _credentials;

  /// Home control-plane storage injected at registry construction; required
  /// for workspace-trust provisioning. Null only for `const`-constructed
  /// capabilities outside the registry (tests).
  final HomeStorage? storage;

  static const toolId = CursorProviderCapability.toolId;

  CursorProviderCredentialsService? get _service => _credentials;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => CursorLiveImport.loadSnapshot(context);

  @override
  List<ModelCatalogSource> get catalogSources => [
    CursorAgentCatalogSource(_modelsService),
  ];

  @override
  Listenable get catalogUpdates =>
      _modelsService?.catalogUpdates ?? _noopCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) {
    final service = _modelsService;
    if (service == null) return Future.value();
    return service.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  @override
  String defaultModel({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final fromAgent =
        _modelsService?.defaultModelIdFor(providerId: providerId).trim() ?? '';
    if (fromAgent.isNotEmpty) return fromAgent;
    return resolveDefaultProviderModel(
      this,
      provider: provider,
      providerId: providerId,
    );
  }

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final service = _service;
    if (service == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    return service.probe(provider.id);
  }

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    final service = _service;
    if (service == null) return CredentialActionResult.serviceUnavailable();
    final path = input.pickedPath?.trim() ?? '';
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(providerId),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: input.homeDirectory?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importDirectory =>
        path.isEmpty
            ? CredentialActionResult.failure(
                const CredentialActionFailure(
                  code: CredentialActionFailureCode.pathRequired,
                ),
              )
            : _importCursorPath(
                service,
                providerId: providerId,
                path: path,
                replace: input.replace,
              ),
      ProviderCredentialActionKind.importFile =>
        path.isEmpty
            ? CredentialActionResult.failure(
                const CredentialActionFailure(
                  code: CredentialActionFailureCode.pathRequired,
                ),
              )
            : service.importAuthJsonFile(
                providerId,
                path,
                replace: input.replace,
              ),
      ProviderCredentialActionKind.revoke => service.revokeCredentials(
        providerId,
      ),
    };
  }

  @override
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  }) async {
    final toolRoot = fs.pathContext.join(
      basePath,
      'providers',
      provider.cli.value,
    );
    final probe = await CursorProviderCredentialsService(
      storage: storage ?? _missingHomeStorage(),
      fs: fs as Filesystem,
      basePath: basePath,
    ).probe(provider.id);
    if (!probe.isReady) return null;
    final content = await fs.readString(probe.credentialPath);
    if (content == null || content.trim().isEmpty) return null;
    final relative = fs.pathContext.relative(
      probe.credentialPath,
      from: toolRoot,
    );
    return CredentialFile(relativePath: relative, content: content);
  }

  // ---- Session-home materialization ----

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    if (ctx.isSimple) {
      return _materializeSimpleHome(ctx);
    }
    return _materializeTeamHome(ctx);
  }

  Future<SessionHomeContribution> _materializeSimpleHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths as ConfigProfileDelegate;
    final warnings = <String>[];
    // Isolate under a fake `$HOME` (like mixed mode) so cursor reads the
    // session's `~/.cursor` — plugins/MCP/skills are materialized there.
    // CURSOR_CONFIG_DIR alone does NOT relocate the `.cursor` data dir.
    final home = await sessionMemberHomePreparedForResourceWrites(
      fs: paths.fs,
      tool: const AgentId('cursor'),
      layout: paths.layout,
      workspaceId: ctx.scope.workspaceId,
      sessionId: ctx.scope.sessionId,
      memberId: ctx.scope.memberId,
    );
    if (home == null) {
      throw StateError('cursor simple launch requires isolated member home');
    }
    final layout = CursorHomeLayout(pathContext: paths.workPathContext);
    final cursorDir = layout.cursorDir(home);
    await paths.fs.ensureDir(cursorDir);

    final credentials = CursorProviderCredentialsService(
      storage: storage ?? _missingHomeStorage(),
      fs: paths.fs,
      basePath: paths.basePath,
      // Cross-machine work plane is always POSIX regardless of host OS.
      layout: ctx.crossMachine
          ? CursorHomeLayout(
              pathContext: paths.fs.pathContext,
              platform: CursorHomePlatform.linux,
            )
          : null,
    );
    final provider = await _resolveSimpleCursorProvider(ctx);
    final providerId = provider?.id.trim() ?? '';

    // Provision provider auth into the isolated home so cursor can authenticate
    // (real `~/.cursor` auth is no longer visible once HOME is isolated).
    if (providerId.isNotEmpty && provider != null && provider.isOfficial) {
      if (ctx.crossMachine) {
        final copied =
            await CrossMachineCredentialBridge.materializeCursorCredential(
              storage: storage ?? _missingHomeStorage(),
              catalog: ctx.catalog as ConfigProfilePaths,
              work: paths,
              providerId: providerId,
            );
        if (!copied) {
          warnings.add('cursor_credentials_missing');
        }
      } else if (!(await credentials.probe(providerId)).isReady) {
        warnings.add('cursor_credentials_missing');
      }
    }

    final member =
        ctx.member ?? (throw StateError('Simple launch requires plan.member'));
    await CursorHomeProvisioner(
      fs: paths.fs,
      credentials: credentials,
      layout: layout,
      runtimeLayout: paths.layout,
    ).provision(
      memberHome: home,
      providerId: providerId.isEmpty ? null : providerId,
      member: member,
      busIdle: null,
      forceTeamLeadDelegateMode: false,
      mixed: false,
      promptAlreadyMaterialized: ctx.promptAlreadyMaterialized,
      // Always defer real-$HOME passthrough to SessionConnectOrchestrator after
      // manifest flush. Staging via ManifestFilesystem would SFTP-list the work
      // home (slow on Android SSH). Post-flush uses one remote find+ln script
      // when an SSH profile is available, otherwise the local FS mirror.
      realHomeRoot: null,
      workspaceId: ctx.scope.workspaceId,
      sessionId: ctx.scope.sessionId,
      memberId: ctx.scope.memberId,
      additionalDirectories: ctx.additionalDirectories,
    );

    if (!ctx.hooksAlreadyMaterialized) {
      // 收敛：内部托管 hook（agent-status）经 completer 组装为 managed
      // HookEntry，与用户条目一次 writeHooks 落盘（同渲染 + 去重）。
      final agentStatus = ctx.agentStatus;
      final completer = const HookSeatContextCompleter();
      final assembledHooks = await completer.assemble(
        cli: const AgentId('cursor'),
        member: member,
        providers: [
          if (agentStatus != null)
            RuntimeEventHookContributionProvider(
              endpoint: agentStatus,
              memberId: member.id,
            ),
          ...sessionHomeHookProviders(ctx),
        ],
      );
      await CursorHomeProvisioner(
        fs: paths.fs,
        layout: CursorHomeLayout(pathContext: paths.fs.pathContext),
      ).writeHooks(
        memberHome: home,
        entries: assembledHooks.entries,
        runner: paths.hostEnvironmentForProvision().scriptRunner,
      );
    }

    await _provisionWorkspaceTrust(ctx: ctx, homeRoot: home);
    return SessionHomeContribution(
      environment: CursorLaunchEnvironment.forStandalone(
        homeRoot: home,
        cursorConfigDir: cursorDir,
      ),
      warnings: warnings,
    );
  }

  Future<AppProviderConfig?> _resolveSimpleCursorProvider(
    SessionHomeContext ctx,
  ) async {
    final resolver = CursorProviderSettingsResolver(
      catalog: providerCatalogRepository(
        ctx.catalog as ConfigProfilePaths,
        storage: storage ?? _missingHomeStorage(),
      ),
    );
    var providerId = ctx.member?.provider.trim() ?? '';
    if (providerId.isEmpty) {
      providerId =
          CliToolRegistry.builtIn().defaultOfficialProviderId(
            const AgentId('cursor'),
          ) ??
          '';
    }
    var provider = await resolver.findById(providerId);
    if (provider != null) return provider;

    final providers = await providerCatalogRepository(
      ctx.catalog as ConfigProfilePaths,
      storage: storage ?? _missingHomeStorage(),
    ).loadProviders(const AgentId('cursor'));
    if (providers.length == 1) return providers.first;
    return null;
  }

  Future<SessionHomeContribution> _materializeTeamHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths as ConfigProfileDelegate;
    final cursorDir = paths.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      toolId,
      memberId: ctx.scope.memberId,
    );
    await paths.fs.ensureDir(cursorDir);

    final team = ctx.team;
    final member = ctx.member;
    final mixed = team?.teamMode == TeamMode.mixed;
    final warnings = <String>[];

    if (mixed) {
      final memberId = ctx.scope.memberId?.trim() ?? '';
      final agentHome = await sessionMemberHomePreparedForResourceWrites(
        fs: paths.fs,
        tool: const AgentId('cursor'),
        layout: paths.layout,
        workspaceId: ctx.scope.workspaceId,
        sessionId: ctx.scope.sessionId,
        memberId: memberId.isEmpty ? null : memberId,
      );
      if (agentHome == null) {
        warnings.add('cursor_home_missing');
        return SessionHomeContribution(
          environment: const {},
          warnings: warnings,
        );
      }

      final credentials = CursorProviderCredentialsService(
        storage: storage ?? _missingHomeStorage(),
        fs: paths.fs,
        basePath: paths.basePath,
      );

      if (team != null) {
        final resolver = CursorProviderSettingsResolver(
          catalog: providerCatalogRepository(
            ctx.catalog as ConfigProfilePaths,
            storage: storage ?? _missingHomeStorage(),
          ),
        );
        final provider = await resolver.resolveForLaunch(
          team: team,
          member: member,
        );
        if (provider == null) {
          warnings.add('cursor_provider_missing');
        } else {
          final providerId = provider.id;
          if (ctx.crossMachine) {
            final copied =
                await CrossMachineCredentialBridge.materializeCursorCredential(
                  storage: storage ?? _missingHomeStorage(),
                  catalog: ctx.catalog as ConfigProfilePaths,
                  work: paths,
                  providerId: providerId,
                );
            if (!copied) {
              warnings.add('cursor_credentials_missing');
            }
          } else if (!(await credentials.probe(providerId)).isReady) {
            warnings.add('cursor_credentials_missing');
          }
        }
      } else {
        warnings.add('cursor_provider_missing');
      }

      final busIdle = ctx.busIdle;
      if (member != null && member.isValid && busIdle == null) {
        warnings.add('cursor_bus_idle_missing');
      }

      final agentStatus = ctx.agentStatus;
      if (!ctx.hooksAlreadyMaterialized) {
        // 收敛：内部托管 hook（bus idle / agent-status）经 completer 组装为
        // managed HookEntry，与用户条目一次 writeHooks 落盘（同渲染 + 去重）。
        // cursor 不支持 stopFailure / permissionRequest 原生事件——writer 跳过
        // 并警告（bus stop 经 completer stop 条目生效，与旧 overlay 一致）。
        final completer = const HookSeatContextCompleter();
        final assembledHooks = await completer.assemble(
          cli: const AgentId('cursor'),
          member: member,
          providers: [
            if (mixed) const BusAwarenessHookContributionProvider(),
            if (busIdle != null && member != null && member.isValid)
              BusIdleHookContributionProvider(
                endpoint: busIdle,
                memberId: member.id,
              ),
            if (agentStatus != null && member != null && member.isValid)
              RuntimeEventHookContributionProvider(
                endpoint: agentStatus,
                memberId: member.id,
              ),
            ...sessionHomeHookProviders(ctx),
          ],
        );
        await CursorHomeProvisioner(
          fs: (ctx.paths as ConfigProfileDelegate).fs,
          layout: CursorHomeLayout(
            pathContext: (ctx.paths as ConfigProfileDelegate).fs.pathContext,
          ),
        ).writeHooks(
          memberHome: agentHome,
          entries: assembledHooks.entries,
          runner: (ctx.paths as ConfigProfileDelegate)
              .hostEnvironmentForProvision()
              .scriptRunner,
        );
      }

      await _provisionWorkspaceTrust(ctx: ctx, homeRoot: agentHome);
      return SessionHomeContribution(
        environment: CursorLaunchEnvironment.forMixed(
          homeRoot: agentHome,
          useWslPaths: false,
          cursorConfigDir: CursorHomeLayout(
            pathContext: paths.fs.pathContext,
          ).cursorDir(agentHome),
        ),
        warnings: warnings,
      );
    }

    // Non-mixed team fallback (cursor is not native-team-launchable, so this is
    // effectively unreachable) — still HOME-isolate for consistency.
    final home = await sessionMemberHomePreparedForResourceWrites(
      fs: paths.fs,
      tool: const AgentId('cursor'),
      layout: paths.layout,
      workspaceId: ctx.scope.workspaceId,
      sessionId: ctx.scope.sessionId,
      memberId: ctx.scope.memberId,
    );
    if (home == null) {
      throw StateError('cursor team launch requires isolated member home');
    }
    final cursorConfigDir = CursorHomeLayout(
      pathContext: paths.workPathContext,
    ).cursorDir(home);
    await paths.fs.ensureDir(cursorConfigDir);
    await _provisionWorkspaceTrust(ctx: ctx, homeRoot: home);
    return SessionHomeContribution(
      environment: CursorLaunchEnvironment.forStandalone(
        homeRoot: home,
        cursorConfigDir: cursorConfigDir,
      ),
      warnings: warnings,
    );
  }

  Future<void> _provisionWorkspaceTrust({
    required SessionHomeContext ctx,
    required String homeRoot,
  }) async {
    final directories = [
      if ((ctx.workingDirectory ?? '').trim().isNotEmpty)
        ctx.workingDirectory!.trim(),
      for (final directory in ctx.additionalDirectories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    if (directories.isNotEmpty) {
      await WorkspaceTrustProvisioner(
        layout: (ctx.paths as ConfigProfileDelegate).layout,
        fs: (ctx.paths as ConfigProfileDelegate).fs,
        storage: storage ?? _missingHomeStorage(),
      ).provisionWorkspace(
        workspaceId: ctx.scope.workspaceId,
        directories: directories,
        tools: const [CursorProviderCapability.toolId],
      );
    }
    await CursorWorkspaceTrustProvisioner(
      fs: (ctx.paths as ConfigProfileDelegate).fs,
      usesPosixPaths: storage?.usesPosixPaths ?? false,
    ).provisionLaunchWorkspaces(
      homeRoot: homeRoot,
      workingDirectory: ctx.workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );
  }

  HomeStorage _missingHomeStorage() {
    throw StateError(
      'CursorProviderHost was constructed without HomeStorage; workspace '
      'trust provisioning and credential actions require storage threaded via '
      'CliBootstrap.',
    );
  }
}

Future<CredentialActionResult> _importCursorPath(
  CursorProviderCredentialsService service, {
  required String providerId,
  required String path,
  required bool replace,
}) async {
  if (path.endsWith('auth.json')) {
    return service.importAuthJsonFile(providerId, path, replace: replace);
  }
  return service.importFromCursorDirectory(providerId, path, replace: replace);
}

final _noopCatalogUpdates = _NoopListenable();

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
