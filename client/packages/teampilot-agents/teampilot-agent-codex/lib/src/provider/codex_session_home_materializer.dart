import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../codex_agent_definition.dart';
import '../hook_support.dart';
import '../hook_writer.dart';
import 'codex_auth_artifacts.dart';
import 'codex_home_provisioner.dart';
import 'codex_hook_contributions.dart';
import 'codex_managed_hook_overlay.dart';
import 'codex_official_provider.dart';
import 'codex_provider.dart';
import 'codex_provider_credentials_service.dart';
import 'codex_provider_settings_resolver.dart';

/// Renders a Codex member session home.
///
/// Host services are consumed through the injected [AgentHostEnvironment]:
/// prompt assembly, workspace trust and trusted project keys.
final class CodexSessionHomeMaterializer implements SessionHomeMaterializer {
  const CodexSessionHomeMaterializer({
    this.storage,
    this.catalog,
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  /// Home control-plane storage; drives credential copy and path semantics.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  static const toolId = CodexProviderCapability.toolId;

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
      'CodexSessionHomeMaterializer: no AppProviderCatalog; '
      'provider settings will be skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
    final providerCatalog = _catalogFor(ctx.catalog);
    final codexHome = paths.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      toolId,
      memberId: ctx.scope.memberId,
    );

    final member = ctx.member;
    final team = ctx.team;
    final mixed = team?.teamMode == TeamMode.mixed;
    final warnings = <SessionHomeWarning>[];

    await _provisionWorkspaceTrust(
      workspaceId: ctx.scope.workspaceId,
      workingDirectory: ctx.workingDirectory ?? '',
      additionalDirectories: ctx.additionalDirectories,
    );

    await paths.fs.ensureDir(codexHome);
    try {
      await paths.layout.ensureSessionOwnsCodexTmpPlugins(
        ctx.scope.workspaceId,
        ctx.scope.sessionId,
        bindings: codexCacheBindings,
        memberId: ctx.scope.memberId,
      );
    } on Object catch (e) {
      warnings.add(SessionHomeWarning.generic('codex_tmp_plugins: $e'));
    }

    final resolver = CodexProviderSettingsResolver(catalog: providerCatalog);
    AppProviderConfig? provider;
    if (team != null) {
      provider = await resolver.resolveForLaunch(team: team, member: member);
    } else if (ctx.isSimple) {
      final required =
          member ?? (throw StateError('Simple launch requires plan.member'));
      var fromMember = required.provider.trim();
      if (fromMember.isEmpty) {
        fromMember =
            const CodexProviderCapability().defaultOfficialProviderId ?? '';
      }
      provider = await resolver.findById(fromMember);
      provider ??= await _resolveSoleCodexProvider(providerCatalog);
    }

    if (provider == null) {
      warnings.add(
        const SessionHomeWarning.providerMissing(
          diagnosticCode: 'codex_provider_missing',
        ),
      );
    } else {
      final host = paths.hostEnvironmentForProvision();
      final overlayParts = <String>[];
      if (!ctx.hooksAlreadyMaterialized) {
        final busIdle = mixed ? ctx.busIdle : null;
        final installsManagedHooks =
            (busIdle != null || ctx.agentStatus != null) &&
            member != null &&
            member.isValid;
        if (installsManagedHooks) {
          overlayParts.add(
            CodexManagedHookOverlay.build(
              launchSecurityPolicy: LaunchSecurityPolicy.fullAccess,
            ),
          );
        }
        // Managed hooks (team-bus Stop → /idle, agent-status lifecycle) come
        // from the completer; rendered together with user hooks in ONE pass.
        // Agent-status hooks: simple + team whenever stamped — not mixed-gated.
        final agentStatus = ctx.agentStatus;
        final completer = const HookSeatContextCompleter();
        final assembledHooks = await completer.assemble(
          cli: const AgentId('codex'),
          member: member,
          providers: [
            if (mixed) const CodexBusAwarenessHookProvider(),
            if (busIdle != null && member != null && member.isValid)
              CodexBusIdleHookProvider(endpoint: busIdle, memberId: member.id),
            if (agentStatus != null && member != null && member.isValid)
              CodexRuntimeEventHookProvider(
                endpoint: agentStatus,
                memberId: member.id,
              ),
            ...codexSessionHomeHookProviders(ctx),
          ],
        );
        final allEntries = assembledHooks.entries;
        if (allEntries.isNotEmpty) {
          const writer = CodexHookWriter();
          final hooksDir = paths.joinWork(codexHome, 'hooks');
          final result =
              await ManagedHookProvisioner(
                fs: paths.fs,
                joinWork: paths.joinWork,
                atomicWrite: true,
                logPrefix: '[hook-writer] codex',
              ).provision(
                writer: writer,
                entries: allEntries,
                ctx: HookRenderContext(
                  hooksDir: hooksDir,
                  runner: host.scriptRunner,
                  glueBuilder: const GlueScriptBuilder(),
                ),
              );
          final fragment = result.configFragments['config.toml'] as String?;
          if (fragment != null && fragment.trim().isNotEmpty) {
            overlayParts.add(fragment);
          }
        }
      }
      final busOverlay = overlayParts.isEmpty
          ? null
          : overlayParts.join('\n\n');
      final trustedDirectories = await _trustedProjectDirectories(
        fs: paths.fs,
        workingDirectory: ctx.workingDirectory ?? '',
        additionalDirectories: ctx.additionalDirectories,
      );
      try {
        if (ctx.crossMachine && isOfficialCodexOAuthProvider(provider)) {
          await _materializeCodexAuth(
            catalog: ctx.catalog,
            work: paths,
            providerId: provider.id,
          );
        }
        await CodexHomeProvisioner(
          fs: paths.fs,
          usesPosixPaths: storage?.usesPosixPaths ?? false,
        ).provision(
          codexHome: codexHome,
          provider: provider,
          busOverlayToml: busOverlay,
          trustedProjectDirectories: trustedDirectories,
          storedAuthPath: _storedCodexAuthPath(paths, provider),
          reasoningEffortOverride: _resolveCodexEffort(
            team: team,
            member: member,
            provider: provider,
            profileEffort: member?.effort ?? '',
          ),
          contextWindowOverride: resolveModelContextWindow(
            provider,
            model: member?.model ?? provider.defaultModel,
            entryId: member?.model ?? provider.defaultModel,
          ),
          providerDir: paths.joinWork(
            paths.basePath,
            'providers',
            'codex',
            provider.id,
          ),
        );
      } on CodexHomeProvisionException catch (e) {
        warnings.add(
          SessionHomeWarning.unavailable(
            diagnosticCode: 'codex_config_invalid: $e',
          ),
        );
      }
    }

    final environment = <String, String>{
      'CODEX_HOME': paths.normalizeWork(codexHome),
      ...await McpCredentialsStore(fs: paths.fs).readOAuthEnv(codexHome),
    };

    if (!ctx.promptAlreadyMaterialized) {
      final promptHub = hostEnvironment.promptHub;
      if (promptHub != null) {
        await promptHub(
          cli: const AgentId('codex'),
          ctx: PromptMaterializeContext(
            paths: paths,
            scope: ctx.scope,
            member: member,
            forceTeamLeadDelegateMode: team?.forceTeamLeadDelegateMode ?? false,
            mixed: mixed,
          ),
        );
      }
    }

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  Future<void> _provisionWorkspaceTrust({
    required String workspaceId,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) {
    final directories = [
      if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
      for (final directory in additionalDirectories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    final hook = hostEnvironment.workspaceTrust;
    if (hook == null) {
      // The host installs this hook before any session launch; absence means a
      // test/bare bootstrap. Session metadata still carries trust flags.
      hostEnvironment.logger.debug(
        'CodexSessionHomeMaterializer: workspaceTrust hook not installed; '
        'skipping workspace-level pre-trust',
      );
      return Future.value();
    }
    return hook(
      toolId: toolId,
      workspaceId: workspaceId,
      directories: directories,
    );
  }

  Future<AppProviderConfig?> _resolveSoleCodexProvider(
    AppProviderCatalog providerCatalog,
  ) async {
    final providers = await providerCatalog.loadProviders(
      const AgentId('codex'),
    );
    if (providers.length == 1) return providers.first;
    return null;
  }

  /// Copies the control-plane `auth.json` to the work machine.
  Future<bool> _materializeCodexAuth({
    required SessionHomePaths catalog,
    required SessionHomeDelegate work,
    required String providerId,
  }) async {
    final home = _requireStorage();
    final catalogSvc = CodexProviderCredentialsService(
      storage: home,
      fs: catalog.fs,
      basePath: catalog.basePath,
    );
    final src = catalogSvc.credentialPath(providerId);
    final bytes = await catalog.fs.readBytes(src);
    if (bytes == null || bytes.isEmpty) return false;

    final dest = work.joinWork(
      work.basePath,
      'providers',
      'codex',
      providerId,
      CodexAuthArtifacts.authFileName,
    );
    await work.fs.ensureDir(work.fs.pathContext.dirname(dest));
    await work.fs.writeBytes(dest, bytes);
    return true;
  }

  AgentHomeStorage _requireStorage() {
    final home = storage;
    if (home == null) {
      throw StateError(
        'CodexSessionHomeMaterializer was constructed without storage; '
        'credential materialization requires the registry storage.',
      );
    }
    return home;
  }

  static String _resolveCodexEffort({
    required TeamProfile? team,
    required TeamMemberConfig? member,
    required AppProviderConfig provider,
    String? profileEffort,
  }) {
    if (profileEffort != null && profileEffort.trim().isNotEmpty) {
      return profileEffort.trim();
    }
    const capability = CodexProviderCapability();
    return resolveLaunchEffort(
      capability: capability,
      cli: const AgentId('codex'),
      context: EffortResolveContext(
        team: team,
        member: member,
        provider: provider,
        model: member?.model.isNotEmpty == true
            ? member!.model
            : provider.defaultModel,
      ),
    );
  }

  static String? _storedCodexAuthPath(
    SessionHomeDelegate paths,
    AppProviderConfig provider,
  ) {
    if (!isOfficialCodexOAuthProvider(provider)) return null;
    return paths.joinWork(
      paths.basePath,
      'providers',
      'codex',
      provider.id,
      CodexAuthArtifacts.authFileName,
    );
  }

  Future<List<String>> _trustedProjectDirectories({
    required AgentFileSystem fs,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) async {
    final keys = await agentCollectTrustedProjectKeys(
      fs: fs,
      usesPosixPaths: storage?.usesPosixPaths ?? false,
      directories: [
        if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
        for (final directory in additionalDirectories)
          if (directory.trim().isNotEmpty) directory.trim(),
      ],
    );
    return keys.toList(growable: false);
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
