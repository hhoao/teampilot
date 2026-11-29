import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../capabilities/awareness_plugin.dart';
import '../capabilities/idle_plugin.dart';
import '../capabilities/opencode_hook_writer.dart';
import '../opencode_agent_definition.dart';
import '../opencode_config.dart';
import '../opencode_shared_plugin_deps.dart';
import 'opencode_credential_kind.dart';
import 'opencode_credential_materializer.dart';
import 'opencode_data_layout.dart';
import 'opencode_hook_contributions.dart';
import 'opencode_model_namespace.dart';
import 'opencode_models_service.dart';
import 'opencode_provider.dart';
import 'opencode_provider_settings_resolver.dart';

/// Assembles profile-provided hooks before the OpenCode-specific writer.
///
/// OpenCode's endpoint plugins remain target-native because its HookCapability
/// has no native HTTP action; user/resource hooks still share the same
/// target-neutral deduplication and validation path as the other CLIs.
Future<List<HookEntry>> assembleOpencodeHookEntries({
  required Iterable<HookEntry> entries,
  TeamMemberConfig? member,
  HookContributionProvider? hookLibraryProvider,
  HookContributionProvider? runtimeEventProvider,
  Iterable<HookContributionProvider> resourceHookProviders = const [],
}) async {
  final result = await const HookSeatContextCompleter().assemble(
    cli: const AgentId('opencode'),
    supportsHttp: false,
    member: member,
    providers: [
      if (runtimeEventProvider != null) runtimeEventProvider,
      ...resourceHookProviders,
      if (resourceHookProviders.isEmpty)
        hookLibraryProvider ?? UserHookContributionProvider(entries: entries),
    ],
  );
  return result.entries;
}

/// Renders an OpenCode session home: shared plugin deps, `opencode.json`
/// overlays, managed hooks and credential env.
final class OpencodeSessionHomeMaterializer implements SessionHomeMaterializer {
  const OpencodeSessionHomeMaterializer({
    this.storage,
    this.catalog,
    this.modelsService,
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  /// Home control-plane storage; decides whether the host loopback bridge exe
  /// is reachable (native backend).
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  /// Live models.dev catalog (namespace resolution).
  final OpencodeModelsService? modelsService;

  static const toolId = OpencodeProviderCapability.toolId;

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
      'OpencodeSessionHomeMaterializer: no AppProviderCatalog; provider '
      'settings will be skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
    final providerCatalog = _catalogFor(ctx.catalog);
    final opencodeDir = paths.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      toolId,
      memberId: ctx.scope.memberId,
    );
    final team = ctx.team;
    final member = ctx.member;
    final mixed = team?.teamMode == TeamMode.mixed;
    final warnings = <SessionHomeWarning>[];

    await paths.fs.ensureDir(opencodeDir);

    // Seed shared plugin deps on home/control plane (local npm), then inherit
    // into the work-plane session dir. Never npm-install on paths.fs (SFTP).
    // Seed failures become warnings so launch env (OPENCODE_DB, …) still applies.
    try {
      final depsSw = Stopwatch()..start();
      await OpencodeSharedPluginDeps(
        layout: ctx.catalog.layout,
        fs: ctx.catalog.fs,
      ).ensureSharedInstalled();
      hostEnvironment.logger.debug(
        '[session-launch] opencode ensure-shared-plugin-deps '
        'session=${ctx.scope.sessionId} ms=${depsSw.elapsedMilliseconds}',
      );
      final inheritSw = Stopwatch()..start();
      await paths.layout.ensureSessionInheritsOpencodePluginDeps(
        ctx.scope.workspaceId,
        ctx.scope.sessionId,
        bindings: opencodeCacheBindings,
        memberId: ctx.scope.memberId,
      );
      hostEnvironment.logger.debug(
        '[session-launch] opencode inherit-plugin-deps '
        'session=${ctx.scope.sessionId} ms=${inheritSw.elapsedMilliseconds}',
      );
    } on Object catch (e) {
      warnings.add(SessionHomeWarning.generic('opencode_plugin_deps: $e'));
    }

    final configPath = paths.joinWork(
      opencodeDir,
      OpencodeProviderCapability.opencodeConfigFileName,
    );
    var config = await paths.readSettingsFile(configPath);
    var changed = false;
    AppProviderConfig? launchProvider;

    if (team != null) {
      launchProvider = await OpencodeProviderSettingsResolver(
        catalog: providerCatalog,
      ).resolveForLaunch(team: team, member: member);
      if (launchProvider == null) {
        warnings.add(
          const SessionHomeWarning.providerMissing(
            diagnosticCode: 'opencode_provider_missing',
          ),
        );
      }
    } else if (ctx.isSimple) {
      final required =
          member ?? (throw StateError('Simple launch requires plan.member'));
      final resolver = OpencodeProviderSettingsResolver(
        catalog: providerCatalog,
      );
      var fromMember = required.provider.trim();
      if (fromMember.isEmpty) {
        fromMember =
            const OpencodeProviderCapability().defaultOfficialProviderId ?? '';
      }
      launchProvider = await resolver.findById(fromMember);
      launchProvider ??= await resolver.resolveSole();
    }

    // A custom id carries its picked namespace as a prefix (`opencode-go/<id>`)
    // because it has no catalog entry to infer from. Catalog ids stay bare and
    // resolve their namespace from the provider binding + model list.
    final modelRef = parseOpencodeModelRef(member?.model);
    final memberModel = modelRef?.modelId ?? (member?.model ?? '').trim();
    final modelNamespace =
        modelRef?.namespace ??
        (launchProvider != null
            ? _modelNamespace(launchProvider, memberModel)
            : (member?.provider.trim() ?? ''));

    if (launchProvider != null) {
      config = mergeOpencodeProvider(config, launchProvider);
      final effort = _resolveOpencodeEffort(
        team: team,
        member: member,
        provider: launchProvider,
        profileEffort: member?.effort ?? '',
      );
      if (effort.isNotEmpty) {
        config = mergeOpencodeReasoningEffort(
          config,
          launchProvider,
          effort,
          memberModel: memberModel,
          providerId: modelNamespace,
        );
      }
      final contextWindow = resolveModelContextWindow(
        launchProvider,
        model: memberModel,
        entryId: memberModel,
      );
      if (contextWindow != null) {
        config = mergeOpencodeContextWindow(
          config,
          launchProvider,
          contextWindow,
          memberModel: memberModel,
          providerId: modelNamespace,
        );
      }
      changed = true;
    }

    if (member != null) {
      final withModel = mergeOpencodeDefaultModel(
        config,
        providerId: modelNamespace,
        modelId: memberModel,
      );
      if (!identical(withModel, config)) {
        config = withModel;
        changed = true;
      }
      final withAgent = mergeOpencodeDefaultAgent(config, member.agent);
      if (!identical(withAgent, config)) {
        config = withAgent;
        changed = true;
      }
    }

    const securityPolicy = LaunchSecurityPolicy.fullAccess;
    final securedConfig = mergeOpencodeSecurityPolicy(config, securityPolicy);
    if (!identical(securedConfig, config)) {
      config = securedConfig;
      changed = true;
    }

    final workDirs = <String>[
      for (final dir in ctx.additionalDirectories)
        if (dir.trim().isNotEmpty) paths.normalizeWork(dir.trim()),
    ];
    if (workDirs.isNotEmpty) {
      config = mergeOpencodeExternalDirectories(config, workDirs);
      changed = true;
    }

    if (!ctx.promptAlreadyMaterialized) {
      final promptHub = hostEnvironment.promptHub;
      if (promptHub != null) {
        final promptContribution = await promptHub(
          cli: const AgentId('opencode'),
          ctx: PromptMaterializeContext(
            paths: paths,
            scope: ctx.scope,
            member: member,
            forceTeamLeadDelegateMode: team?.forceTeamLeadDelegateMode ?? false,
            mixed: mixed,
            additionalDirectories: workDirs,
          ),
        );
        if (promptContribution.written) {
          changed = true;
        }
      }
    }

    if (mixed && member != null && member.isValid) {
      await _writeAwarenessPlugin(paths: paths, opencodeDir: opencodeDir);
      config = mergeOpencodeBusAwarenessPlugin(
        config,
        opencodeBusAwarenessPrompt(member: member),
      );
      changed = true;
    }

    final busIdle = ctx.busIdle;
    if (mixed && busIdle != null && member != null && member.isValid) {
      final port = busIdle.port;
      if (port != null) {
        await _writeIdlePlugin(paths: paths, opencodeDir: opencodeDir);
        config = mergeOpencodeIdlePlugin(
          config,
          member.id,
          port,
          token: busIdle.token,
          sessionId: busIdle.sessionId,
        );
        if (!busIdle.isRemote) {
          final bridgePath = hostEnvironment.busBridgePath?.call(storage);
          config = mergeOpencodeTeammateBusMcp(
            config,
            member.id,
            port,
            sessionId: busIdle.sessionId ?? ctx.sessionId,
            bridgePath: bridgePath,
          );
        }
        changed = true;
      } else {
        warnings.add(
          const SessionHomeWarning.unavailable(
            diagnosticCode: 'opencode_bus_idle_port_missing',
          ),
        );
      }
    }

    // Runtime events are represented as HookEntry values and rendered through
    // the same assembler and HookCapability writer as user/resource hooks.
    final agentStatus = ctx.agentStatus;
    final runtimeEventProvider =
        agentStatus != null && member != null && member.isValid
        ? OpencodeRuntimeEventHookProvider(
            endpoint: agentStatus,
            memberId: member.id,
          )
        : null;

    if (!ctx.hooksAlreadyMaterialized || runtimeEventProvider != null) {
      // User hooks bridge: generated JS plugin (event hook + tool-keyed hooks),
      // plus glue scripts under `<opencodeDir>/hooks/` (paths referenced by the
      // plugin's execFile commands). Plugin entry merges into the `plugin`
      // array, coexisting with agent-status / idle entries (dedup by path).
      final assembledHookEntries = await assembleOpencodeHookEntries(
        entries: ctx.hooksAlreadyMaterialized ? const [] : ctx.hooks,
        member: member,
        hookLibraryProvider: ctx.hooksAlreadyMaterialized
            ? null
            : ctx.hookLibraryProvider,
        runtimeEventProvider: runtimeEventProvider,
        resourceHookProviders: ctx.hooksAlreadyMaterialized
            ? const []
            : ctx.resourceProviders.hooks,
      );
      if (assembledHookEntries.isNotEmpty) {
        const writer = OpencodeHookWriter();
        final hooksDir = paths.joinWork(opencodeDir, 'hooks');
        final result =
            await ManagedHookProvisioner(
              fs: paths.fs,
              joinWork: paths.joinWork,
              pathContext: paths.workPathContext,
              atomicWrite: true,
              ensureParentDirs: true,
              logPrefix: '[hook-writer] opencode',
              targetOverride: (fileName) =>
                  fileName == opencodeUserHooksPluginFileName
                  ? paths.joinWork(opencodeDir, fileName)
                  : null,
            ).provision(
              writer: writer,
              entries: assembledHookEntries,
              ctx: HookRenderContext(
                hooksDir: hooksDir,
                runner: paths.hostEnvironmentForProvision().scriptRunner,
                glueBuilder: const GlueScriptBuilder(),
                generatedScriptDirectory: opencodeDir,
              ),
            );
        final fragment =
            result.configFragments['opencode.json'] as Map<String, Object?>?;
        if (fragment != null) {
          config = mergeOpencodePluginEntries(
            config,
            ((fragment[opencodePluginsKey] as List?) ?? const []),
          );
          changed = true;
        }
      }
    }

    if (changed) {
      await paths.writeJsonIfChanged(configPath, config);
    }

    if (launchProvider != null &&
        OpencodeCredentialKindResolver.needsCredential(launchProvider) &&
        ctx.crossMachine) {
      final copied = await _materializeOpencodeAuth(
        work: paths,
        provider: launchProvider,
      );
      if (!copied) {
        warnings.add(
          const SessionHomeWarning.credentialsMissing(
            diagnosticCode: 'opencode_credentials_missing',
          ),
        );
      }
    }

    final normalizedOpencodeDir = paths.normalizeWork(opencodeDir);
    final environment = <String, String>{
      OpencodeProviderCapability.configDirEnv: normalizedOpencodeDir,
      // Absolute OPENCODE_DB → Database.Path (anomalyco/opencode).
      OpencodeProviderCapability.dbPathEnv: paths.normalizeWork(
        paths.pathContext.join(opencodeDir, 'opencode.db'),
      ),
      OpencodeProviderCapability.cliConfigContentEnv:
          OpencodeProviderCapability.cliConfigContent,
    };
    if (launchProvider != null) {
      final authContent = OpencodeCredentialMaterializer.authJsonContent(
        launchProvider,
      );
      if (authContent != null) {
        environment[OpencodeProviderCapability.authContentEnv] = authContent;
      } else if (OpencodeCredentialKindResolver.needsCredential(
        launchProvider,
      )) {
        warnings.add(
          const SessionHomeWarning.credentialsMissing(
            diagnosticCode: 'opencode_credentials_missing',
          ),
        );
      }
    }

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  /// Upstream namespace for [model] under [provider].
  ///
  /// One "OpenCode" catalog row covers both the Go subscription and the free
  /// Zen layer; the live `models.dev` cache tells us which ids the subscription
  /// serves, with [OpencodeModelCatalog] as the offline fallback.
  String _modelNamespace(AppProviderConfig provider, String model) {
    final subscription = opencodeSubscriptionKey(provider);
    final live = subscription.isEmpty
        ? const <String>[]
        : modelsService?.modelIdsFor(providerId: subscription) ??
              const <String>[];
    return OpencodeModelNamespace.forModel(
      provider: provider,
      modelId: model,
      subscriptionModels: live.isEmpty ? null : live,
    );
  }

  Future<void> _writeIdlePlugin({
    required SessionHomeDelegate paths,
    required String opencodeDir,
  }) async {
    final pluginPath = paths.joinWork(opencodeDir, opencodeIdlePluginFileName);
    final existing = await paths.fs.readString(pluginPath);
    if (existing == opencodeIdlePluginSource) {
      return;
    }
    await paths.fs.atomicWrite(pluginPath, opencodeIdlePluginSource);
  }

  Future<void> _writeAwarenessPlugin({
    required SessionHomeDelegate paths,
    required String opencodeDir,
  }) async {
    final pluginPath = paths.joinWork(
      opencodeDir,
      opencodeAwarenessPluginFileName,
    );
    final existing = await paths.fs.readString(pluginPath);
    if (existing == opencodeAwarenessPluginSource) {
      return;
    }
    await paths.fs.atomicWrite(pluginPath, opencodeAwarenessPluginSource);
  }

  static String _resolveOpencodeEffort({
    required TeamProfile? team,
    required TeamMemberConfig? member,
    required AppProviderConfig provider,
    String? profileEffort,
  }) {
    if (profileEffort != null && profileEffort.trim().isNotEmpty) {
      return profileEffort.trim();
    }
    const capability = OpencodeProviderCapability();
    return resolveLaunchEffort(
      capability: capability,
      cli: const AgentId('opencode'),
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

  /// Copies the provider auth artifact onto the work plane.
  Future<bool> _materializeOpencodeAuth({
    required SessionHomeDelegate work,
    required AppProviderConfig provider,
  }) async {
    if (!OpencodeCredentialMaterializer.isReady(provider)) return false;
    final providerId = provider.id.trim();
    final providerDir = work.fs.pathContext.join(
      work.basePath,
      'providers',
      'opencode',
      providerId,
    );
    const layout = OpencodeDataLayout();
    final dest = layout.providerAuthJsonPath(providerDir);
    return await OpencodeCredentialMaterializer.writeAuthArtifact(
          fs: work.fs,
          basePath: work.basePath,
          provider: provider,
        ) &&
        (await work.fs.stat(dest)).isFile;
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
