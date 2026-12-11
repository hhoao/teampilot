import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import 'codex_effort_catalog.dart';
import 'codex_models_service.dart';
import 'codex_official_provider.dart';

abstract final class CodexFormExtraKeys {
  static const effort = 'effort';
}

final class _CodexStaticCatalogSource implements ModelCatalogSource {
  const _CodexStaticCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => const [];
}

/// Codex provider metadata: catalog/form/model/effort/credential declarations.
///
/// [CodexProviderHost] extends this with live import, live catalogs,
/// credential actions and session-home materialization; both live in this
/// package.
base class CodexProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        ManagedProviderCliBindingCapability,
        ModelContextWindowCapability {
  const CodexProviderCapability();

  // ---- ModelContextWindowCapability ----
  // `codex_config_toml_composer` writes `model_context_window` from the
  // provider's per-model `contextWindow`, so the compose override is live.
  @override
  bool get supportsContextWindowOverride => true;

  @override
  int? reportedContextWindow({
    required String providerId,
    required String modelId,
  }) => null;

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('codex');

  @override
  String? get defaultOfficialProviderId => null;

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    if (provider == null) return providerId.trim();
    if (provider.apiKey.trim().isNotEmpty) {
      return apiModelCatalogSourceKey(
        provider.baseUrl,
        ApiModelCatalogProtocol.openAi,
      );
    }
    return isOfficialCodexOAuthProvider(provider)
        ? codexCliModelSourceKey
        : providerId.trim();
  }

  @override
  String? get sharedRowId => 'openai-official';

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final preset = CodexProviderPresets.byId('openai-official')!.template;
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
  bool get supportsOAuthCredentials => true;
  @override
  bool get usesLlmConfigJsonPreview => false;

  // ---- ProviderFormCapability ----
  @override
  List<AppProviderPreset> get presets => CodexProviderPresets.all;

  @override
  String get effortConfigKey => CodexFormExtraKeys.effort;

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

  // ---- ProviderModelCapability ----
  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => const [
    _CodexStaticCatalogSource(),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {}

  // ---- ProviderCredentialCapability ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      isOfficialCodexOAuthProvider(provider);

  /// The official OpenAI row offers account sign-in *and* an API key, so the
  /// provider form shows its auth-method switch instead of hiding the key.
  /// A typed key lands in `auth.json` as `OPENAI_API_KEY` and, because the
  /// generated auth wins over imported OAuth tokens at launch, takes
  /// precedence over a completed sign-in.
  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => false;

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        labelArgs: {'loginName': 'OpenAI'},
        primary: true,
        showWhenReady: false,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
        labelArgs: {'path': '~/.codex'},
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importFile,
        labelArgs: {'fileName': 'auth.json'},
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.revoke,
        showWhenReady: true,
      ),
    ];
  }

  @override
  String get credentialRevokeConfirmMessageKey =>
      'provider.credentialsRevokeConfirm';

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async =>
      CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async => CredentialActionResult.serviceUnavailable();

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

  @override
  Future<CredentialFile?> exportCredential({
    required AgentWritableFileSystem fs,
    required String basePath,
    required String home,
    required AppProviderConfig provider,
  }) async => null;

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

  static const toolId = 'codex';
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
