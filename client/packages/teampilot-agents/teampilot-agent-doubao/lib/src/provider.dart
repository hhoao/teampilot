import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'provider/doubao_model_catalog.dart';

/// Effort levels accepted by `doubao --effort`.
const doubaoEffortLevels = [
  'none',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

/// Official Doubao login is an enterprise account. Model ids come from
/// `doubao model list --json` and stay empty until that command returns some.
final class DoubaoProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        ModelCatalogLoadingCapability,
        ModelDisplayNameCapability {
  const DoubaoProviderCapability();

  static final DoubaoModelCatalog _sharedCatalog = DoubaoModelCatalog();

  /// Replaces the process-wide catalog in tests. Production leaves this null.
  @visibleForTesting
  static DoubaoModelCatalog? debugCatalog;

  static DoubaoModelCatalog get modelCatalog => debugCatalog ?? _sharedCatalog;

  @override
  AgentId get catalogCli => const AgentId('doubao');

  @override
  String? get defaultOfficialProviderId => 'doubao';

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) async => const ProviderCatalogSnapshot();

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

  @override
  List<AppProviderPreset> get presets => const [
    AppProviderPreset(
      id: 'doubao',
      label: 'Doubao',
      template: AppProviderConfig(
        id: 'doubao',
        cli: AgentId('doubao'),
        name: 'Doubao',
        websiteUrl: 'https://www.doubao.com',
        category: AppProviderCategory.official,
        isOfficial: true,
        icon: 'doubao',
      ),
    ),
  ];

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => const [_DoubaoLiveModels()];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  Listenable get catalogUpdates => modelCatalog.updates;

  @override
  bool isModelCatalogLoading(String providerId) =>
      modelCatalog.isLoading(providerId);

  @override
  String? modelDisplayName({
    required String providerId,
    required String modelId,
  }) => modelCatalog.displayNameFor(providerId: providerId, modelId: modelId);

  @override
  String defaultModel({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final fromCli = modelCatalog.defaultModelFor(providerId).trim();
    if (fromCli.isNotEmpty) return fromCli;
    return resolveDefaultProviderModel(
      this,
      provider: provider,
      providerId: providerId,
    );
  }

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) => modelCatalog.ensureLoaded(
    providerId: providerId,
    executable: executable,
    forceRefresh: forceRefresh,
  );

  @override
  bool appliesTo(AppProviderConfig provider) => false;

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) =>
      const [];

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
  }) async => CredentialActionResult.unsupported();

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => true;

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

  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.team;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.member;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) => true;

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => doubaoEffortLevels;

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      'medium';
}

final class _DoubaoLiveModels implements ModelCatalogSource {
  const _DoubaoLiveModels();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final id = providerId.trim().isEmpty
        ? (provider?.id.trim() ?? '')
        : providerId.trim();
    return DoubaoProviderCapability.modelCatalog.modelIdsFor(id);
  }
}
