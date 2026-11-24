import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../../../utils/logging/logger.dart';
import '../../../chat/team_bus/mcp/bus_bridge_locator.dart';
import '../../../io/filesystem.dart';
import '../../../provider/cross_machine_credential_bridge.dart';
import '../../../provider/provider_catalog_access.dart';
import '../../../resource/providers/hook_library_contribution_provider.dart';
import '../../../resource/providers/runtime_event_hook_contribution_provider.dart';
import '../../../storage/home_storage.dart';
import '../../../storage/runtime_context.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/cli_tool_registry.dart';
import '../../registry/config_profile/config_profile_context.dart';
import '../../../../l10n/l10n_extensions.dart';
import '../../registry/prompt/prompt_hub_service.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

export 'package:teampilot_agents_bundle/built_in_capabilities.dart';

/// OpenCode model catalog from the live models.dev fetch, falling back to the
/// built-in static [OpencodeModelCatalog] (offline / first run before fetch).
final class OpencodeCatalogSource implements ModelCatalogSource {
  const OpencodeCatalogSource(this._modelsService);

  final OpencodeModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final catalogKey = provider != null
        ? opencodeStagingProviderKey(provider)
        : providerId;
    final primary = _modelsForCatalogKey(catalogKey);
    if (provider == null) return primary;
    // One catalog row spans two upstream namespaces: the paid subscription and
    // the free Zen tier. The picker lists both, grouped by `modelGroups`.
    if (opencodeSubscriptionKey(provider).isEmpty) return primary;
    final zen = _modelsForCatalogKey(OpencodeModelNamespace.zen);
    return [
      ...primary,
      for (final model in zen)
        if (!primary.contains(model)) model,
    ];
  }

  List<String> _modelsForCatalogKey(String catalogKey) =>
      _catalogModelsFor(_modelsService, catalogKey);
}

/// Live `models.dev` ids for [catalogKey], falling back to the built-in table.
List<String> _catalogModelsFor(
  OpencodeModelsService? service,
  String catalogKey,
) {
  final live = service?.modelIdsFor(providerId: catalogKey) ?? const <String>[];
  if (live.isNotEmpty) return live;
  return OpencodeModelCatalog.knownModelsForProvider(catalogKey);
}

/// Host side of the OpenCode provider: live import/models.dev catalogs, the
/// provider form's extra section and session-home materialization.
final class OpencodeProviderHost extends OpencodeProviderCapability
    implements SessionHomeMaterializer {
  OpencodeProviderHost({OpencodeModelsService? modelsService, this.storage})
    : _modelsService = modelsService;

  final OpencodeModelsService? _modelsService;

  /// Home control-plane storage injected at registry construction; decides
  /// whether the host loopback bridge exe is reachable (native backend).
  /// Null only for `const`-constructed capabilities outside the registry
  /// (tests), where the seat is treated as local-native.
  final HomeStorage? storage;

  static const toolId = OpencodeProviderCapability.toolId;
  static const opencodeConfigFileName =
      OpencodeProviderCapability.opencodeConfigFileName;
  static const agentsFileName = OpencodeProviderCapability.agentsFileName;
  static const configDirEnv = OpencodeProviderCapability.configDirEnv;
  static const dbPathEnv = OpencodeProviderCapability.dbPathEnv;
  static const authContentEnv = OpencodeProviderCapability.authContentEnv;
  static const cliConfigContentEnv =
      OpencodeProviderCapability.cliConfigContentEnv;
  static const cliConfigContent = OpencodeProviderCapability.cliConfigContent;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => OpencodeLiveImport.loadSnapshot(context);

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    final l10n = context.l10n;
    return OpencodeProviderFormSection(
      subscription:
          props.extra[OpencodeFormExtraKeys.subscription]?.toString() ?? '',
      onSubscriptionChanged: (value) {
        props.onExtraChanged({
          ...props.extra,
          OpencodeFormExtraKeys.subscription: value,
        });
      },
      title: l10n.appProvider.opencodeSubscription,
      onLabel: l10n.appProvider.opencodeSubscriptionOn,
      offLabel: l10n.appProvider.opencodeSubscriptionOff,
    );
  }

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) {
    final subscription = opencodeSubscriptionKey(provider);
    if (subscription.isEmpty) return const [];
    final go = _catalogModelsFor(_modelsService, subscription);
    final zen = [
      for (final model in _catalogModelsFor(
        _modelsService,
        OpencodeModelNamespace.zen,
      ))
        if (!go.contains(model)) model,
    ];
    return [
      if (go.isNotEmpty)
        ProviderModelGroup(namespace: subscription, models: go),
      if (zen.isNotEmpty)
        ProviderModelGroup(namespace: OpencodeModelNamespace.zen, models: zen),
    ];
  }

  @override
  List<ModelCatalogSource> get catalogSources => [
    OpencodeCatalogSource(_modelsService),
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
    return service.ensureLoaded(forceRefresh: forceRefresh);
  }

  // ---- Session-home materialization ----

  /// Assembles profile-provided hooks before the OpenCode-specific writer.
  /// OpenCode's endpoint plugins remain target-native because its HookCapability
  /// has no native HTTP action; user/resource hooks still share the same
  /// target-neutral deduplication and validation path as the other CLIs.
  static Future<List<HookEntry>> assembleHookEntries({
    required Iterable<HookEntry> entries,
    TeamMemberConfig? member,
    HookContributionProvider? hookLibraryProvider,
    RuntimeEventHookContributionProvider? runtimeEventProvider,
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

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths as ConfigProfileDelegate;
    final opencodeDir = paths.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      toolId,
      memberId: ctx.scope.memberId,
    );
    final team = ctx.team;
    final member = ctx.member;
    final mixed = team?.teamMode == TeamMode.mixed;
    final warnings = <String>[];

    await paths.fs.ensureDir(opencodeDir);

    // Seed shared plugin deps on home/control plane (local npm), then inherit
    // into the work-plane session dir. Never npm-install on paths.fs (SFTP).
    // Seed failures become warnings so launch env (OPENCODE_DB, …) still applies.
    try {
      final depsSw = Stopwatch()..start();
      await OpencodeSharedPluginDeps(
        layout: (ctx.catalog as ConfigProfilePaths).layout,
        fs: (ctx.catalog as ConfigProfilePaths).fs,
      ).ensureSharedInstalled();
      appLogger.d(
        '[session-launch] opencode ensure-shared-plugin-deps '
        'session=${ctx.scope.sessionId} ms=${depsSw.elapsedMilliseconds}',
      );
      final inheritSw = Stopwatch()..start();
      await paths.layout.ensureSessionInheritsOpencodePluginDeps(
        ctx.scope.workspaceId,
        ctx.scope.sessionId,
        memberId: ctx.scope.memberId,
      );
      appLogger.d(
        '[session-launch] opencode inherit-plugin-deps '
        'session=${ctx.scope.sessionId} ms=${inheritSw.elapsedMilliseconds}',
      );
    } on Object catch (e) {
      warnings.add('opencode_plugin_deps: $e');
    }

    final configPath = paths.joinWork(opencodeDir, opencodeConfigFileName);
    var config = await paths.readSettingsFile(configPath);
    var changed = false;
    AppProviderConfig? launchProvider;

    if (team != null) {
      launchProvider = await _resolver(
        ctx.catalog as ConfigProfilePaths,
      ).resolveForLaunch(team: team, member: member);
      if (launchProvider == null) {
        warnings.add('opencode_provider_missing');
      }
    } else if (ctx.isSimple) {
      final required =
          member ?? (throw StateError('Simple launch requires plan.member'));
      final resolver = _resolver(ctx.catalog as ConfigProfilePaths);
      var fromMember = required.provider.trim();
      if (fromMember.isEmpty) {
        fromMember =
            CliToolRegistry.builtIn().defaultOfficialProviderId(
              const AgentId('opencode'),
            ) ??
            '';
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

    final securityPolicy = LaunchSecurityPolicy.fullAccess;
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
      final promptContribution = await const PromptHubService().provisionForCli(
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
          final localNative =
              storage == null ||
              storage!.context.mode == StorageBackendMode.native;
          final bridgePath = localNative ? BusBridgeLocator.resolve() : null;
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
        warnings.add('opencode_bus_idle_port_missing');
      }
    }

    // Runtime events are represented as HookEntry values and rendered through
    // the same assembler and HookCapability writer as user/resource hooks.
    final agentStatus = ctx.agentStatus;
    final runtimeEventProvider =
        agentStatus != null && member != null && member.isValid
        ? RuntimeEventHookContributionProvider(
            endpoint: agentStatus,
            memberId: member.id,
          )
        : null;

    if (!ctx.hooksAlreadyMaterialized || runtimeEventProvider != null) {
      // User hooks bridge: generated JS plugin (event hook + tool-keyed hooks),
      // plus glue scripts under `<opencodeDir>/hooks/` (paths referenced by the
      // plugin's execFile commands). Plugin entry merges into the `plugin`
      // array, coexisting with agent-status / idle entries (dedup by path).
      final assembledHookEntries = await assembleHookEntries(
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
        final writer = const OpencodeHookWriter();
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
      final copied = await CrossMachineCredentialBridge.materializeOpencodeAuth(
        catalog: ctx.catalog as ConfigProfilePaths,
        work: paths,
        provider: launchProvider,
      );
      if (!copied) {
        warnings.add('opencode_credentials_missing');
      }
    }

    final normalizedOpencodeDir = paths.normalizeWork(opencodeDir);
    final environment = <String, String>{
      configDirEnv: normalizedOpencodeDir,
      // Absolute OPENCODE_DB → Database.Path (anomalyco/opencode).
      dbPathEnv: paths.normalizeWork(
        paths.pathContext.join(opencodeDir, 'opencode.db'),
      ),
      cliConfigContentEnv: cliConfigContent,
    };
    if (launchProvider != null) {
      final authContent = _authContentForLaunch(launchProvider);
      if (authContent != null) {
        environment[authContentEnv] = authContent;
      } else if (OpencodeCredentialKindResolver.needsCredential(
        launchProvider,
      )) {
        warnings.add('opencode_credentials_missing');
      }
    }

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  String? _authContentForLaunch(AppProviderConfig provider) =>
      OpencodeCredentialMaterializer.authJsonContent(provider);

  OpencodeProviderSettingsResolver _resolver(ConfigProfilePaths catalog) =>
      OpencodeProviderSettingsResolver(
        catalog: providerCatalogRepository(
          catalog,
          storage: storage ?? _missingHomeStorage(),
        ),
      );

  /// Upstream namespace for [model] under [provider].
  ///
  /// One "OpenCode" catalog row covers both the Go subscription and the free
  /// Zen layer; the live `models.dev` cache tells us which ids the subscription
  /// serves, with [OpencodeModelCatalog] as the offline fallback.
  String _modelNamespace(AppProviderConfig provider, String model) {
    final subscription = opencodeSubscriptionKey(provider);
    final live = subscription.isEmpty
        ? const <String>[]
        : _modelsService?.modelIdsFor(providerId: subscription) ??
              const <String>[];
    return OpencodeModelNamespace.forModel(
      provider: provider,
      modelId: model,
      subscriptionModels: live.isEmpty ? null : live,
    );
  }

  Future<void> _writeIdlePlugin({
    required ConfigProfileDelegate paths,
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
    required ConfigProfileDelegate paths,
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

  HomeStorage _missingHomeStorage() {
    throw StateError(
      'OpencodeProviderHost was constructed without HomeStorage; storage use requires the '
      'registry configured with CliBootstrap(storage: …).',
    );
  }
}

final _noopCatalogUpdates = _NoopListenable();

final class _NoopListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
