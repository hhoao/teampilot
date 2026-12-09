import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/codebuddy_auth_store.dart';
import '../provider/codebuddy_config_option_snapshot.dart';
import '../provider/codebuddy_models_service.dart';
import '../provider_presets.dart';

/// Offline reasoning-effort hints for the CLI's models.
///
/// Model ids themselves come from the live ACP catalog; this map only fills
/// the effort picker before the first live load.
abstract final class CodebuddyModelCatalog {
  const CodebuddyModelCatalog._();

  /// Reasoning-effort levels the CLI advertises for each model; models absent
  /// from this map get no effort picker. The live ACP catalog supersedes it.
  static const effortByModel = <String, List<String>>{
    'hy4free': ['high'],
    'hy4std': ['high'],
    'hy3': ['low', 'medium', 'high', 'xhigh'],
    'hy3-x': ['low', 'medium', 'high', 'xhigh'],
    'deepseek-v4.1-flash': ['low', 'high', 'max'],
    'glm-5.3': ['low', 'high', 'max'],
    'glm-5.3-flash': ['low', 'high', 'max'],
    'glm-5.2': ['low', 'medium', 'high', 'xhigh'],
    'space-bunny': ['low', 'medium', 'high', 'xhigh', 'max'],
    'minimax-m3.1-flash': ['low', 'medium', 'high', 'xhigh', 'max'],
    'minimax-m2.7': ['low', 'medium', 'high', 'xhigh'],
    'kimi-k3.1-pro': ['low', 'high', 'max'],
    'kimi-k3-1': ['low', 'medium', 'high', 'xhigh'],
    'kimi-k2.8-preview': ['low', 'high', 'max'],
    'deepseek-v4-pro': ['low', 'medium', 'high', 'xhigh'],
    'step-5-preview': ['low', 'medium', 'high'],
    'mimo-v2.6-pro': ['low', 'medium', 'high', 'xhigh'],
  };
}

final class _CodebuddyCatalogSource implements ModelCatalogSource {
  const _CodebuddyCatalogSource(this._modelsService);

  final CodebuddyModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    // Custom OpenAI-compatible endpoints do not use the account catalog.
    if (provider != null && provider.baseUrl.trim().isNotEmpty) {
      return const [];
    }
    final live =
        _modelsService?.modelIdsFor(providerId: provider?.id ?? providerId) ??
        const <String>[];
    if (live.isNotEmpty) return live;
    // Official rows are account-bound: the live ACP probe plus its disk cache
    // is the only source. The bundled table goes stale as models ship and
    // retire, so an empty catalog must stay empty instead of offering dead ids.
    if (provider != null && provider.isOfficial) return const [];
    return const [];
  }
}

/// CodeBuddy provider stack: models.json + settings.json in the
/// isolated `CODEBUDDY_CONFIG_DIR`, API key supplied through the process env
/// (`CODEBUDDY_API_KEY`) so it never lands on disk.
final class CodebuddyProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        InteractiveCliLoginCapability,
        RefreshableProviderModelCapability,
        ModelDescriptionCapability,
        ModelCreditCapability,
        SessionHomeMaterializer,
        AcpConfigOptionCatalogCapability,
        AcpPreferenceDefaultsCapability,
        ManagedProviderCliBindingCapability {
  const CodebuddyProviderCapability({
    this.sessionHomeHost,
    this.loginHost,
    this.storage,
    this.modelsService,
  });

  /// Home control-plane storage injected at registry construction; required to
  /// read the provider catalog while materializing a session home.
  final AgentHomeStorage? storage;
  final ProviderSessionHomeHost? sessionHomeHost;
  final ProviderLoginHost? loginHost;

  /// Live account catalog (`codebuddy --acp` probe); absent in the
  /// pre-configure registry (tests / arg assembly).
  final CodebuddyModelsService? modelsService;

  static const configDirEnvKey = 'CODEBUDDY_CONFIG_DIR';

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('codebuddy');

  @override
  String? get defaultOfficialProviderId => 'codebuddy';

  @override
  String? get sharedRowId => null;

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final preset = CodebuddyProviderPresets.byId('codebuddy')!.template;
    return preset.copyWith(
      id: managedProviderId,
      name: '${preset.name} ($managedProviderName)',
    );
  }

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) async => const ProviderCatalogSnapshot();

  // ---- ProviderDisplayCapability ----
  @override
  bool get hasModelPanel => false;
  @override
  bool get showModelCount => false;
  @override
  bool get supportsDelegate => false;
  @override
  bool get supportsOAuthCredentials => false;
  @override
  bool get usesLlmConfigJsonPreview => false;

  // ---- ProviderFormCapability ----
  @override
  List<AppProviderPreset> get presets => CodebuddyProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => [
    _CodebuddyCatalogSource(modelsService),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  // ---- AcpConfigOptionCatalogCapability ----

  @override
  List<AcpConfigOptionDescriptor>? declaredConfigOptions(String providerId) {
    final cached = modelsService?.configOptionsFor(providerId: providerId);
    if (cached == null) return null;
    return [
      // The model selector has its own chip on landing; the `mode` option is
      // kept because it is the landing permission control (the client's
      // two-value security submenu stands in only until this list arrives).
      for (final option in cached)
        if (option.category != 'model')
          AcpConfigOptionDescriptor(
            id: option.id,
            name: option.name,
            category: option.category,
            isBoolean: option.isBoolean,
            currentValue: option.currentValue,
            currentBoolean: option.currentBoolean,
            defaultValue: _preferredValue(option),
            icon: _optionIcon(option.id),
            nameKey: _optionNameKey(option.category),
            choices: [
              for (final choice in option.choices)
                AcpConfigChoiceDescriptor(
                  value: choice.value,
                  name: choice.name,
                  description: choice.description,
                ),
            ],
          ),
    ];
  }

  /// CodeBuddy opens every session in `Always Ask` with the model's own
  /// thinking level; the product default here is a bypassed permission mode
  /// and explicit deep thinking. A value the agent no longer offers is
  /// dropped, so a renamed choice falls back to the agent's own default.
  ///
  /// Keyed by ACP's reserved category: the same table feeds the landing
  /// descriptors ([declaredConfigOptions]) and the attach-time restore of a
  /// seat that has no stored selection.
  static const _preferredAcpValues = <String, String>{
    'mode': 'bypassPermissions',
    'thought_level': 'high',
  };

  @override
  Map<String, String> get preferredAcpValues => _preferredAcpValues;

  String? _preferredValue(CodebuddyConfigOptionSnapshot option) {
    final preferred = _preferredAcpValues[option.category];
    if (preferred == null) return null;
    return option.choices.any((choice) => choice.value == preferred)
        ? preferred
        : null;
  }

  /// Row icon for the options whose category is CodeBuddy's own.
  ///
  /// ACP's reserved categories get their icon from the client; everything
  /// here is vocabulary only this package understands.
  IconData? _optionIcon(String optionId) => switch (optionId) {
    'sandbox' => Icons.lock_outline,
    'multitask' => Icons.account_tree_outlined,
    _ => null,
  };

  /// CodeBuddy's wording for ACP's reserved categories.
  ///
  /// The shared client labels ("Mode" / "Thinking") are deliberately generic;
  /// this package's adapter calls them "Permission Mode" and "Deep Thinking",
  /// so keep that copy here. Custom ids (`sandbox`, `multitask`) use the
  /// shared vocabulary instead.
  String? _optionNameKey(String? category) => switch (category) {
    'mode' => 'codebuddy.configPermissionMode',
    'thought_level' => 'codebuddy.configDeepThinking',
    _ => null,
  };

  /// Capability summary the account bills for [modelId], when reported.
  @override
  String? modelDescription({
    required String providerId,
    required String modelId,
  }) => modelsService?.modelDescriptionFor(
    providerId: providerId,
    modelId: modelId,
  );

  /// Credit multiplier the account bills for [modelId] (`x0.11 credits`).
  @override
  String? modelCreditMultiplier({
    required String providerId,
    required String modelId,
  }) => modelsService?.modelCreditFor(providerId: providerId, modelId: modelId);

  @override
  Listenable get catalogUpdates =>
      modelsService?.catalogUpdates ?? _emptyCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) {
    final service = modelsService;
    if (service == null) return Future.value();
    // Custom OpenAI-compatible endpoints have their own model list; the
    // account catalog only describes the built-in endpoint.
    if (provider != null && provider.baseUrl.trim().isNotEmpty) {
      return Future.value();
    }
    return service.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  // ---- ProviderCredentialCapability (isolated login + interactive TUI) ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      provider.isOfficial && !Platform.isAndroid && !Platform.isIOS;

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      // Kept visible when ready so the user can switch accounts.
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        primary: true,
        showWhenReady: true,
      ),
    ];
  }

  @override
  ProviderCredentialSuccessStyle get credentialSuccessStyle =>
      ProviderCredentialSuccessStyle.signedIn;

  @override
  ProviderCredentialFailureStyle get credentialFailureStyle =>
      ProviderCredentialFailureStyle.signInFailed;

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final store = _authStore;
    if (store == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    final auth = await store.readProviderAuth(provider.id);
    final token = store.accessTokenFor(auth);
    final path = store.providerAuthPath(provider.id);
    final stat = await store.fs.stat(path);
    final ready = token != null || provider.apiKey.trim().isNotEmpty;
    return CredentialProbe(
      providerId: provider.id,
      status: ready ? CredentialStatus.ready : CredentialStatus.missing,
      credentialPath: path,
      updatedAt: stat.isFile ? stat.mtime : null,
    );
  }

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    if (kind != ProviderCredentialActionKind.login) {
      return CredentialActionResult.unsupported();
    }
    final store = _authStore;
    if (store == null) {
      return CredentialActionResult.serviceUnavailable();
    }
    final login = await store.readLoginAuth(providerId);
    if (login == null) {
      return CredentialActionResult.failure(
        const CredentialActionFailure(
          code: CredentialActionFailureCode.verifyFailed,
        ),
      );
    }
    final written = await store.writeProviderAuth(providerId, login);
    return written
        ? CredentialActionResult.success
        : CredentialActionResult.failure(
            const CredentialActionFailure(
              code: CredentialActionFailureCode.verifyFailed,
            ),
          );
  }

  /// The CLI's TUI owns the login flow; there is no headless login command.
  @override
  List<String> get loginArguments => const [];

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) => loginHost!.buildLoginDialog(
    context,
    provider: provider,
    executable: executable,
  );

  CodebuddyAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return CodebuddyAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
    );
  }

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) =>
      provider.isOfficial && !Platform.isAndroid && !Platform.isIOS;

  // ---- CredentialBindingCapability (no concept: isolated) ----
  @override
  bool get supportsCredentialBinding => false;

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
  }) async => null;

  // ---- CliEffortCapability ----
  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) {
    final service = modelsService;
    if (service != null && service.hasLoadedCatalog) {
      return service.liveEffortOptions(model).isNotEmpty;
    }
    return CodebuddyModelCatalog.effortByModel.containsKey(model.trim());
  }

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) {
    final service = modelsService;
    if (service != null && service.hasLoadedCatalog) {
      final scoped = provider == null
          ? const <String>[]
          : service.effortOptionsFor(providerId: provider.id, modelId: model);
      if (scoped.isNotEmpty) return scoped;
      return service.liveEffortOptions(model);
    }
    return CodebuddyModelCatalog.effortByModel[model.trim()] ?? const [];
  }

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) {
    final candidates = effortCandidates(model: model, provider: provider);
    return candidates.isEmpty ? '' : candidates.last;
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => sessionHomeHost!.materializeSessionHome(ctx);
}

final _emptyCatalogUpdates = _CodebuddyEmptyListenable();

final class _CodebuddyEmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
