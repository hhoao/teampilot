import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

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

/// Official Doubao login is an enterprise account. Model ids come from the
/// live CLI, so this catalog stays empty.
final class DoubaoProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements ProviderCapability {
  const DoubaoProviderCapability();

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
  List<ModelCatalogSource> get catalogSources => const [];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.hidden;

  @override
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {}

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

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
