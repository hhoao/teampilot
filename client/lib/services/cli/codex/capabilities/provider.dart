import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/foundation.dart';

import '../../../../models/app_provider_config.dart';
import '../../../../models/credential_action_result.dart';
import '../../../../models/credential_probe.dart';
import '../../../../models/team_config.dart';
import '../../../../utils/workspace/trusted_project_paths.dart';
import '../../../hook/glue_script_builder.dart';
import '../../../chat/launch/staging/manifest/work_plane_paths.dart';
import '../../../mcp/mcp_credentials_store.dart';
import '../../../provider/credential_binding.dart';
import '../../../provider/cross_machine_credential_bridge.dart';
import '../../../provider/passthrough_provider_form_capability.dart';
import '../../../provider/provider_catalog_access.dart';
import '../../../provider/workspace_trust_provisioner.dart';
import '../../../io/filesystem.dart';
import '../../../remote/remote_credential_materializer.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/hook_capability.dart';
import '../../registry/capabilities/prompt_capability.dart';
import '../../registry/capabilities/provider_capability.dart';
import '../../registry/cli_tool_registry.dart';
import '../../registry/config_profile/config_profile_context.dart';
import '../../registry/config_profile/hook_seat_context_completer.dart';
import '../../registry/hook/managed_hook_provisioner.dart';
import '../../registry/prompt/prompt_hub_service.dart';
import '../../../resource/providers/runtime_event_hook_contribution_provider.dart';
import '../../../resource/providers/endpoint_hook_contribution_provider.dart';
import '../../../resource/providers/bus_awareness_hook_contribution_provider.dart';
import '../provider/codex_auth_artifacts.dart';
import '../provider/codex_effort_catalog.dart';
import '../provider/codex_home_provisioner.dart';
import '../provider/codex_hook_writer.dart';
import '../provider/codex_live_import.dart';
import '../provider/codex_model_catalog.dart';
import '../provider/codex_models_service.dart';
import '../provider/codex_managed_hook_overlay.dart';
import '../provider/codex_official_provider.dart';
import '../provider/codex_provider_credentials_service.dart';
import '../provider/codex_provider_settings_resolver.dart';
import '../../../provider/api_model_catalog_service.dart';
import '../provider_presets.dart';
import '../../registry/capabilities/provider_session_home.dart';

abstract final class CodexFormExtraKeys {
  static const effort = 'effort';
}

/// Model catalogs for Codex: the `/models` endpoint for API-key providers,
/// the CLI's own `debug models` catalog for account (OAuth) rows, then the
/// bundled static fallback.
final class CodexCatalogSource implements ModelCatalogSource {
  const CodexCatalogSource(this._modelsService, this._cliModelsService);

  final ApiModelCatalogService? _modelsService;
  final CodexModelsService? _cliModelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final live = provider?.apiKey.trim().isNotEmpty == true
        ? _modelsService?.modelIdsFor(providerId: provider?.id ?? providerId) ??
              const []
        : const <String>[];
    if (live.isNotEmpty) return live;
    // The CLI's bundled catalog describes the signed-in account; custom
    // OpenAI-compatible endpoints have their own model list.
    final canUseCliCatalog =
        provider == null || isOfficialCodexOAuthProvider(provider);
    if (canUseCliCatalog) {
      final fromCli =
          _cliModelsService?.modelIdsFor(providerId: providerId) ?? const [];
      if (fromCli.isNotEmpty) return fromCli;
    }
    return CodexModelCatalog.knownModelsForProviderId(
      providerId,
      provider: provider,
    );
  }
}

/// Codex provider 全栈:目录/表单/模型/凭证/effort。
final class CodexProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        SessionHomeMaterializer,
        RefreshableProviderModelCapability {
  CodexProviderCapability({
    ApiModelCatalogService? modelsService,
    CodexProviderCredentialsService? credentials,
    this.cliModelsService,
    this.storage,
  }) : _modelsService = modelsService,
       _credentials = credentials;

  final ApiModelCatalogService? _modelsService;
  final CodexProviderCredentialsService? _credentials;

  /// Live `codex debug models` catalog; absent in the pre-configure registry.
  final CodexModelsService? cliModelsService;

  /// Home control-plane storage injected at registry construction; required
  /// for workspace-trust provisioning. Null only for `const`-constructed
  /// capabilities outside the registry (tests).
  final HomeStorage? storage;

  CodexProviderCredentialsService? get _service => _credentials;

  // ---- ProviderCatalogCapability ----
  @override
  AgentIdentityRef get catalogCli => const AgentId('codex');

  @override
  String? get defaultOfficialProviderId => null;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => CodexLiveImport.loadSnapshot(context);

  // ---- ProviderDisplayCapability ----
  @override
  bool get hasModelPanel => false;
  @override
  bool get showModelCount => false;
  @override
  bool get supportsDelegate => false;
  @override
  bool get supportsOAuthCredentials => true;
  @override
  bool get usesLlmConfigJsonPreview => false;

  // ---- ProviderFormCapability ----
  @override
  List<AppProviderPreset> get presets => CodexProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => {'auth': <String, Object?>{}};

  @override
  String defaultApiKeyField() => 'OPENAI_API_KEY';

  @override
  Map<String, Object?> extraFromExisting(AppProviderConfig? existing) {
    final config = existing?.config ?? defaultConfig();
    return {
      CodexFormExtraKeys.effort:
          config['model_reasoning_effort']?.toString() ?? '',
    };
  }

  @override
  Map<String, Object?> extraFromPreset(AppProviderPreset preset) => {
    CodexFormExtraKeys.effort:
        preset.template.config['model_reasoning_effort']?.toString() ?? '',
  };

  @override
  Map<String, Object?> buildConfig(ProviderFormInput input) {
    final config = Map<String, Object?>.from(input.config);
    final effort =
        input.extra[CodexFormExtraKeys.effort]?.toString().trim() ?? '';
    if (effort.isEmpty) {
      config.remove('model_reasoning_effort');
    } else {
      config['model_reasoning_effort'] = effort;
    }
    return config;
  }

  // ---- ProviderModelCapability (live OpenAI/CLI catalogs + static) ----
  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => [
    CodexCatalogSource(_modelsService, cliModelsService),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) {
    return ProviderModelPickerMode.catalogWithCustomEntry;
  }

  @override
  late final Listenable catalogUpdates = _mergedCatalogUpdates();

  Listenable _mergedCatalogUpdates() {
    final http = _modelsService;
    final cli = cliModelsService;
    return Listenable.merge([
      if (http != null) http.catalogUpdates,
      if (cli != null) cli.catalogUpdates,
    ]);
  }

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    if (provider == null) return;
    // API-key rows answer from their own `/models` endpoint; account (OAuth)
    // rows get the CLI's bundled catalog, which a plain API call cannot see.
    if (provider.apiKey.trim().isNotEmpty) {
      await _modelsService?.ensureLoaded(
        providerId: providerId,
        provider: provider,
        forceRefresh: forceRefresh,
      );
      return;
    }
    if (provider.baseUrl.trim().isNotEmpty) return;
    await cliModelsService?.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  // ---- ProviderCredentialCapability ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      isOfficialCodexOAuthProvider(provider);

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => appliesTo(provider);

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        primary: true,
        showWhenReady: false,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importFile,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.revoke,
        showWhenReady: true,
      ),
    ];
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
    return switch (kind) {
      ProviderCredentialActionKind.login => service.runAuthLogin(providerId),
      ProviderCredentialActionKind.importGlobal => service.importFromGlobal(
        providerId,
        homeDirectory: input.homeDirectory?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importFile => service.importFromFile(
        providerId,
        input.pickedPath?.trim() ?? '',
        replace: input.replace,
      ),
      ProviderCredentialActionKind.importDirectory =>
        CredentialActionResult.unsupported(),
      ProviderCredentialActionKind.revoke => service.revokeCredentials(
        providerId,
      ),
    };
  }

  @override
  bool get supportsCredentialBinding => false;

  // ---- CredentialBindingCapability (no concept: fall back to isolated) ----
  @override
  CredentialBindingKind defaultBinding(AppProviderConfig provider) =>
      CredentialBindingKind.isolated;

  @override
  Map<String, Object?> withBinding(
    Map<String, Object?> config,
    CredentialBindingKind binding,
  ) => withCredentialBinding(config, binding);

  // ---- CredentialExportCapability ----
  @override
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  }) async {
    final path = CodexProviderCredentialsService(
      storage: storage ?? _missingHomeStorage(),
      fs: fs as Filesystem,
      basePath: basePath,
    ).credentialPath(provider.id);
    final content = await fs.readString(path);
    if (content == null || content.trim().isEmpty) return null;
    return CredentialFile(
      relativePath: '${provider.id}/${CodexAuthArtifacts.authFileName}',
      content: content,
    );
  }

  // ---- CliEffortCapability ----
  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.team;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.member;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.provider;

  @override
  bool isApplicable({required String model}) =>
      CodexEffortCatalog.modelSupportsEffort(model);

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => CodexEffortCatalog.levelsForModel(model);

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) {
    final fromProvider =
        provider?.config['model_reasoning_effort']?.toString().trim() ?? '';
    if (fromProvider.isNotEmpty) return fromProvider;
    return CodexEffortCatalog.defaultLevel;
  }

  // ---- Session-home materialization (formerly CodexConfigProfileCapability) ----

  static const toolId = 'codex';

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
    final codexHome = paths.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      toolId,
      memberId: ctx.scope.memberId,
    );

    final member = ctx.member;
    final team = ctx.team;
    final mixed = team?.teamMode == TeamMode.mixed;
    final warnings = <String>[];

    await _provisionWorkspaceTrust(
      paths: paths,
      workspaceId: ctx.scope.workspaceId,
      workingDirectory: ctx.workingDirectory ?? '',
      additionalDirectories: ctx.additionalDirectories,
    );

    await paths.fs.ensureDir(codexHome);
    try {
      await paths.layout.ensureSessionOwnsCodexTmpPlugins(
        ctx.scope.workspaceId,
        ctx.scope.sessionId,
        memberId: ctx.scope.memberId,
      );
    } on Object catch (e) {
      warnings.add('codex_tmp_plugins: $e');
    }

    final resolver = _codexResolver(
      ctx.catalog,
      storage: storage ?? _missingHomeStorage(),
    );
    AppProviderConfig? provider;
    if (team != null) {
      provider = await resolver.resolveForLaunch(team: team, member: member);
    } else if (ctx.isSimple) {
      final required =
          member ?? (throw StateError('Simple launch requires plan.member'));
      var fromMember = required.provider.trim();
      if (fromMember.isEmpty) {
        fromMember =
            CliToolRegistry.builtIn().defaultOfficialProviderId(
              const AgentId('codex'),
            ) ??
            '';
      }
      provider = await resolver.findById(fromMember);
      provider ??= await _resolveSoleCodexProvider(ctx.catalog);
    }

    if (provider == null) {
      warnings.add('codex_provider_missing');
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
        final allEntries = assembledHooks.entries;
        if (allEntries.isNotEmpty) {
          final writer = const CodexHookWriter();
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
        paths: paths,
        workingDirectory: ctx.workingDirectory ?? '',
        additionalDirectories: ctx.additionalDirectories,
      );
      try {
        if (ctx.crossMachine && isOfficialCodexOAuthProvider(provider)) {
          await CrossMachineCredentialBridge.materializeCodexAuth(
            storage: storage ?? _missingHomeStorage(),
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
          providerDir: paths.joinWork(
            paths.basePath,
            'providers',
            'codex',
            provider.id,
          ),
        );
      } on CodexHomeProvisionException catch (e) {
        warnings.add('codex_config_invalid: $e');
      }
    }

    final environment = <String, String>{
      'CODEX_HOME': paths.normalizeWork(codexHome),
      ...await McpCredentialsStore(fs: paths.fs).readOAuthEnv(codexHome),
    };

    if (!ctx.promptAlreadyMaterialized) {
      await const PromptHubService().provisionForCli(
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

    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  Future<void> _provisionWorkspaceTrust({
    required ConfigProfileDelegate paths,
    required String workspaceId,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) {
    return WorkspaceTrustProvisioner(
      layout: paths.layout,
      fs: paths.fs,
      storage: storage ?? _missingHomeStorage(),
    ).provisionWorkspace(
      workspaceId: workspaceId,
      directories: [
        if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
        for (final directory in additionalDirectories)
          if (directory.trim().isNotEmpty) directory.trim(),
      ],
      tools: const [CodexProviderCapability.toolId],
    );
  }

  HomeStorage _missingHomeStorage() {
    throw StateError(
      'CodexProviderCapability was constructed without HomeStorage; workspace '
      'trust provisioning and credential actions require storage threaded via '
      'CliBootstrap.',
    );
  }

  Future<AppProviderConfig?> _resolveSoleCodexProvider(
    ConfigProfilePaths catalog,
  ) async {
    final providers = await providerCatalogRepository(
      catalog,
      storage: storage ?? _missingHomeStorage(),
    ).loadProviders(const AgentId('codex'));
    if (providers.length == 1) return providers.first;
    return null;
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
    final capability = CodexProviderCapability();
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
    ConfigProfileDelegate paths,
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
    required ConfigProfileDelegate paths,
    required String workingDirectory,
    List<String> additionalDirectories = const [],
  }) async {
    final keys = await collectTrustedProjectKeys(
      fs: paths.fs,
      usesPosixPaths: storage?.usesPosixPaths ?? false,
      directories: [
        if (workingDirectory.trim().isNotEmpty) workingDirectory.trim(),
        for (final directory in additionalDirectories)
          if (directory.trim().isNotEmpty) directory.trim(),
      ],
    );
    return keys.toList(growable: false);
  }

  static CodexProviderSettingsResolver _codexResolver(
    ConfigProfilePaths catalog, {
    required HomeStorage storage,
  }) => CodexProviderSettingsResolver(
    basePath: catalog.basePath,
    storage: storage,
    repository: providerCatalogRepository(catalog, storage: storage),
  );
}
