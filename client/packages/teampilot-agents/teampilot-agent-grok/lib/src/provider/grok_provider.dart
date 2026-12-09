import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../grok_constants.dart';
import '../provider_presets.dart';
import 'grok_model_catalog.dart';
import 'grok_models_service.dart';

/// Grok provider metadata: catalog/form/credential/effort declarations.
///
/// The app's `GrokProviderHost` extends this with credential actions, the
/// login terminal and session-home materialization.
base class GrokProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        InteractiveCliLoginCapability,
        RefreshableProviderModelCapability,
        ModelDisplayNameCapability,
        ModelDescriptionCapability,
        ModelContextWindowCapability,
        AcpConfigOptionCatalogCapability {
  const GrokProviderCapability({this.modelsService});

  // ---- ModelContextWindowCapability ----
  // Grok reports the window per model in `session/new`, and consumes no
  // provider-level override: show the reported value, never an editor.
  @override
  bool get supportsContextWindowOverride => false;

  @override
  int? reportedContextWindow({
    required String providerId,
    required String modelId,
  }) => modelsService?.contextWindowFor(
    providerId: providerId,
    modelId: modelId,
  );

  /// Live account catalog (`grok agent stdio` probe); absent in the
  /// pre-configure registry (tests / arg assembly).
  final GrokModelsService? modelsService;

  static const defaultProviderId = GrokConstants.defaultProviderId;

  @override
  AgentId get catalogCli => const AgentId('grok');

  @override
  String? get defaultOfficialProviderId => defaultProviderId;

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
  bool get supportsOAuthCredentials => true;
  @override
  bool get usesLlmConfigJsonPreview => false;

  @override
  List<AppProviderPreset> get presets => GrokProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => [
    GrokCatalogSource(modelsService),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  Listenable get catalogUpdates =>
      modelsService?.catalogUpdates ?? _emptyCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {
    await modelsService?.ensureLoaded(
      providerId: providerId,
      provider: provider,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  // ---- Live catalog labels ----

  @override
  String? modelDisplayName({
    required String providerId,
    required String modelId,
  }) => modelsService?.modelNameFor(providerId: providerId, modelId: modelId);

  @override
  String? modelDescription({
    required String providerId,
    required String modelId,
  }) => modelsService?.modelDescriptionFor(
    providerId: providerId,
    modelId: modelId,
  );

  // ---- AcpConfigOptionCatalogCapability ----

  @override
  List<AcpConfigOptionDescriptor>? declaredConfigOptions(String providerId) {
    final options = modelsService?.configOptionsFor(providerId: providerId);
    if (options == null) return null;
    return [
      for (final option in options)
        if (option.id == 'reasoning_effort')
          option.copyWith(nameKey: 'grok.configReasoningEffort')
        else
          option,
    ];
  }

  // ---- ProviderCredentialCapability (xAI account via grok login) ----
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
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
        showWhenReady: false,
      ),
    ];
  }

  @override
  ProviderCredentialSuccessStyle get credentialSuccessStyle =>
      ProviderCredentialSuccessStyle.signedInSimple;

  @override
  ProviderCredentialFailureStyle get credentialFailureStyle =>
      ProviderCredentialFailureStyle.actionFailedWithName;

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
  List<String> get loginArguments => const ['login', '--device-auth'];

  /// The host supplies the terminal widget.
  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) => throw UnimplementedError('GrokProviderHost builds the login dialog');

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => false;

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

  // ---- Effort: hidden until ACP `reasoning_effort` is wired through the
  // session-home overlay. The model picker still exposes the live ACP options.
  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) => false;

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => const [];

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      '';
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
