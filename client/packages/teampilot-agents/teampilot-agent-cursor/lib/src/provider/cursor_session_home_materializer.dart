import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../cursor_auth_artifacts.dart';
import '../cursor_home_layout.dart';
import '../cursor_launch_environment.dart';
import 'cursor_hook_contributions.dart';
import 'cursor_home_provisioner.dart';
import 'cursor_provider.dart';
import 'cursor_provider_credentials_service.dart';
import 'cursor_provider_settings_resolver.dart';
import 'cursor_workspace_trust_provisioner.dart';

/// Renders a Cursor member session home (isolated fake `$HOME`).
///
/// Host services are consumed through api contracts: provider catalog via
/// [AppProviderCatalog], isolated member home via
/// session home and workspace trust through the injected
/// [AgentHostEnvironment], and prompt assembly through the cursor
/// prompt capability.
final class CursorSessionHomeMaterializer implements SessionHomeMaterializer {
  const CursorSessionHomeMaterializer({
    this.storage,
    this.catalog,
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  /// Home control-plane storage; drives credential handling and path semantics.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  static const toolId = CursorProviderCapability.toolId;

  AppProviderCatalog _catalogFor(SessionHomePaths catalog) {
    final injected = this.catalog;
    if (injected != null) return injected;
    final home = storage;
    if (home != null) {
      try {
        return hostEnvironment.providerCatalogForLaunch(
          storage: home,
          basePath: catalog.basePath,
          fs: catalog.fs,
        );
      } on StateError {
        // Bare bootstrap / tests that never installed the host factory.
      }
    }
    hostEnvironment.logger.warning(
      'CursorSessionHomeMaterializer: no AppProviderCatalog; '
      'provider settings will be skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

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
    final paths = ctx.paths;
    final warnings = <SessionHomeWarning>[];
    // Isolate under a fake `$HOME` (like mixed mode) so cursor reads the
    // session's `~/.cursor` — plugins/MCP/skills are materialized there.
    // CURSOR_CONFIG_DIR alone does NOT relocate the `.cursor` data dir.
    final home = await _memberHome(paths, ctx, memberId: ctx.scope.memberId);
    if (home == null) {
      throw StateError('cursor simple launch requires isolated member home');
    }
    final layout = CursorHomeLayout(pathContext: paths.workPathContext);
    final cursorDir = layout.cursorDir(home);
    await paths.fs.ensureDir(cursorDir);

    final credentials = CursorProviderCredentialsService(
      storage: _requireStorage(),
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
        final copied = await _materializeCursorCredential(
          catalog: ctx.catalog,
          work: paths,
          providerId: providerId,
        );
        if (!copied) {
          warnings.add(
            const SessionHomeWarning.credentialsMissing(
              diagnosticCode: 'cursor_credentials_missing',
            ),
          );
        }
      } else if (!(await credentials.probe(providerId)).isReady) {
        warnings.add(
          const SessionHomeWarning.credentialsMissing(
            diagnosticCode: 'cursor_credentials_missing',
          ),
        );
      }
    }

    final member =
        ctx.member ?? (throw StateError('Simple launch requires plan.member'));
    await CursorHomeProvisioner(
      fs: paths.fs,
      credentials: credentials,
      layout: layout,
      runtimeLayout: paths.layout,
      environment: hostEnvironment,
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
      // Convergence: internal managed hooks (agent-status) are assembled into
      // managed HookEntry values and written with user entries in one pass.
      final agentStatus = ctx.agentStatus;
      final completer = const HookSeatContextCompleter();
      final assembledHooks = await completer.assemble(
        cli: const AgentId('cursor'),
        member: member,
        providers: [
          if (agentStatus != null)
            CursorRuntimeEventHookProvider(
              endpoint: agentStatus,
              memberId: member.id,
            ),
          ...cursorSessionHomeHookProviders(ctx),
        ],
      );
      await CursorHomeProvisioner(
        fs: paths.fs,
        layout: CursorHomeLayout(pathContext: paths.fs.pathContext),
        environment: hostEnvironment,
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
    final providerCatalog = _catalogFor(ctx.catalog);
    final resolver = CursorProviderSettingsResolver(catalog: providerCatalog);
    var providerId = ctx.member?.provider.trim() ?? '';
    if (providerId.isEmpty) {
      providerId =
          const CursorProviderCapability().defaultOfficialProviderId ?? '';
    }
    final provider = await resolver.findById(providerId);
    if (provider != null) return provider;

    final providers = await providerCatalog.loadProviders(
      const AgentId('cursor'),
    );
    if (providers.length == 1) return providers.first;
    return null;
  }

  Future<SessionHomeContribution> _materializeTeamHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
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
    final warnings = <SessionHomeWarning>[];

    if (mixed) {
      final memberId = ctx.scope.memberId?.trim() ?? '';
      final agentHome = await _memberHome(
        paths,
        ctx,
        memberId: memberId.isEmpty ? null : memberId,
      );
      if (agentHome == null) {
        warnings.add(
          const SessionHomeWarning.unavailable(
            diagnosticCode: 'cursor_home_missing',
          ),
        );
        return SessionHomeContribution(
          environment: const {},
          warnings: warnings,
        );
      }

      final credentials = CursorProviderCredentialsService(
        storage: _requireStorage(),
        fs: paths.fs,
        basePath: paths.basePath,
      );

      if (team != null) {
        final resolver = CursorProviderSettingsResolver(
          catalog: _catalogFor(ctx.catalog),
        );
        final provider = await resolver.resolveForLaunch(
          team: team,
          member: member,
        );
        if (provider == null) {
          warnings.add(
            const SessionHomeWarning.providerMissing(
              diagnosticCode: 'cursor_provider_missing',
            ),
          );
        } else {
          final providerId = provider.id;
          if (ctx.crossMachine) {
            final copied = await _materializeCursorCredential(
              catalog: ctx.catalog,
              work: paths,
              providerId: providerId,
            );
            if (!copied) {
              warnings.add(
                const SessionHomeWarning.credentialsMissing(
                  diagnosticCode: 'cursor_credentials_missing',
                ),
              );
            }
          } else if (!(await credentials.probe(providerId)).isReady) {
            warnings.add(
              const SessionHomeWarning.credentialsMissing(
                diagnosticCode: 'cursor_credentials_missing',
              ),
            );
          }
        }
      } else {
        warnings.add(
          const SessionHomeWarning.providerMissing(
            diagnosticCode: 'cursor_provider_missing',
          ),
        );
      }

      final busIdle = ctx.busIdle;
      if (member != null && member.isValid && busIdle == null) {
        warnings.add(
          const SessionHomeWarning.unavailable(
            diagnosticCode: 'cursor_bus_idle_missing',
          ),
        );
      }

      final agentStatus = ctx.agentStatus;
      if (!ctx.hooksAlreadyMaterialized) {
        // Convergence: internal managed hooks (bus idle / agent-status) are
        // assembled by the completer and written with user entries in one
        // pass. Cursor has no native stopFailure / permissionRequest events —
        // the writer skips them with a warning (bus stop still lands via the
        // completer's stop entry, matching the old overlay).
        final completer = const HookSeatContextCompleter();
        final assembledHooks = await completer.assemble(
          cli: const AgentId('cursor'),
          member: member,
          providers: [
            if (mixed) const CursorBusAwarenessHookProvider(),
            if (busIdle != null && member != null && member.isValid)
              CursorBusIdleHookProvider(endpoint: busIdle, memberId: member.id),
            if (agentStatus != null && member != null && member.isValid)
              CursorRuntimeEventHookProvider(
                endpoint: agentStatus,
                memberId: member.id,
              ),
            ...cursorSessionHomeHookProviders(ctx),
          ],
        );
        await CursorHomeProvisioner(
          fs: paths.fs,
          layout: CursorHomeLayout(pathContext: paths.fs.pathContext),
          environment: hostEnvironment,
        ).writeHooks(
          memberHome: agentHome,
          entries: assembledHooks.entries,
          runner: paths.hostEnvironmentForProvision().scriptRunner,
        );
      }

      await _provisionWorkspaceTrust(ctx: ctx, homeRoot: agentHome);
      return SessionHomeContribution(
        environment: CursorLaunchEnvironment.forMixed(
          homeRoot: agentHome,
          dialect: CursorLaunchEnvironment.dialectFor(paths.fs.addressing),
          cursorConfigDir: CursorHomeLayout(
            pathContext: paths.fs.pathContext,
          ).cursorDir(agentHome),
        ),
        warnings: warnings,
      );
    }

    // Non-mixed team fallback (cursor is not native-team-launchable, so this is
    // effectively unreachable) — still HOME-isolate for consistency.
    final home = await _memberHome(paths, ctx, memberId: ctx.scope.memberId);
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

  Future<String?> _memberHome(
    SessionHomeDelegate paths,
    SessionHomeContext ctx, {
    String? memberId,
  }) {
    final hook = hostEnvironment.sessionMemberHome;
    if (hook == null) {
      throw StateError(
        'CursorSessionHomeMaterializer requires the sessionMemberHome host '
        'hook; run through the app registry.',
      );
    }
    return hook(
      fs: paths.fs,
      toolId: toolId,
      layout: paths.layout,
      workspaceId: ctx.scope.workspaceId,
      sessionId: ctx.scope.sessionId,
      memberId: memberId,
    );
  }

  Future<void> _provisionWorkspaceTrust({
    required SessionHomeContext ctx,
    required String homeRoot,
  }) async {
    final paths = ctx.paths;
    final directories = [
      if ((ctx.workingDirectory ?? '').trim().isNotEmpty)
        ctx.workingDirectory!.trim(),
      for (final directory in ctx.additionalDirectories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    final hook = hostEnvironment.workspaceTrust;
    if (hook != null) {
      await hook(
        toolId: toolId,
        workspaceId: ctx.scope.workspaceId,
        directories: directories,
      );
    } else if (directories.isNotEmpty) {
      hostEnvironment.logger.debug(
        'CursorSessionHomeMaterializer: workspaceTrust hook not installed; '
        'skipping workspace-level pre-trust',
      );
    }
    await CursorWorkspaceTrustProvisioner(
      fs: paths.fs,
      usesPosixPaths: storage?.usesPosixPaths ?? false,
    ).provisionLaunchWorkspaces(
      homeRoot: homeRoot,
      workingDirectory: ctx.workingDirectory,
      additionalDirectories: ctx.additionalDirectories,
    );
  }

  /// Copies provider auth (auth.json + `~/.cursor` artifacts) to the work
  /// machine.
  Future<bool> _materializeCursorCredential({
    required SessionHomePaths catalog,
    required SessionHomeDelegate work,
    required String providerId,
  }) async {
    final home = _requireStorage();
    final catalogSvc = CursorProviderCredentialsService(
      storage: home,
      fs: catalog.fs,
      basePath: catalog.basePath,
    );
    final probe = await catalogSvc.probe(providerId);
    if (!probe.isReady) return false;

    final bytes = await catalog.fs.readBytes(probe.credentialPath);
    if (bytes == null || bytes.isEmpty) return false;

    final workSvc = CursorProviderCredentialsService(
      storage: home,
      fs: work.fs,
      basePath: work.basePath,
      // The work plane is always POSIX (SSH remote).
      layout: CursorHomeLayout(
        pathContext: work.workPathContext,
        platform: CursorHomePlatform.linux,
      ),
    );
    final workHome = workSvc.providerHome(providerId);
    final workLayout = workSvc.layout;
    final dest = workLayout.authJson(workHome);
    await work.fs.ensureDir(work.workPathContext.dirname(dest));
    await work.fs.writeBytes(dest, bytes);

    final catalogHome = catalogSvc.providerHome(providerId);
    final catalogLayout = CursorHomeLayout(pathContext: catalog.fs.pathContext);
    final srcCursorDir = catalogLayout.cursorDir(catalogHome);
    final destCursorDir = workLayout.cursorDir(workHome);
    for (final relativePath in [
      ...CursorAuthArtifacts.cursorDirRequired,
      ...CursorAuthArtifacts.cursorDirOptional,
    ]) {
      final src = catalog.fs.pathContext.join(srcCursorDir, relativePath);
      final artifactBytes = await catalog.fs.readBytes(src);
      if (artifactBytes == null || artifactBytes.isEmpty) continue;
      final artifactDest = work.joinWork(destCursorDir, relativePath);
      await work.fs.ensureDir(work.workPathContext.dirname(artifactDest));
      await work.fs.writeBytes(artifactDest, artifactBytes);
    }
    return true;
  }

  AgentHomeStorage _requireStorage() {
    final home = storage;
    if (home == null) {
      throw StateError(
        'CursorSessionHomeMaterializer was constructed without storage; '
        'credential handling requires the registry storage.',
      );
    }
    return home;
  }
}

/// Safe empty catalog for bare bootstraps: no providers, nothing persisted.
final class _EmptyAppProviderCatalog implements AppProviderCatalog {
  const _EmptyAppProviderCatalog();

  @override
  Future<List<AppProviderConfig>> loadProviders(AgentId cli) async => const [];

  @override
  Future<AppProviderConfig?> findById(AgentId cli, String providerId) async =>
      null;

  @override
  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {}
}
