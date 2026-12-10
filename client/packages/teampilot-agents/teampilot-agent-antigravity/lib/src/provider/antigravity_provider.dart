import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import 'antigravity_auth_mode.dart';
import 'antigravity_model_catalog.dart';
import 'antigravity_models_service.dart';

final class _AntigravityCatalogSource implements ModelCatalogSource {
  const _AntigravityCatalogSource(this._modelsService);

  final AntigravityModelsService? _modelsService;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final live =
        _modelsService?.modelIdsFor(providerId: providerId) ?? const [];
    if (live.isNotEmpty) return live;
    // Official rows rely on `agy models` + its cache; the bundled fallback is
    // only for pre-configure callers that pass no provider row.
    if (provider != null && provider.isOfficial) return const [];
    return const [];
  }
}

/// Antigravity provider stack: static model catalog, `agy` interactive login
/// for the official Google account, and per-session settings files under the
/// isolated `HOME` that the ACP capability launches the adapter with.
///
/// API keys never reach `settings.json`; they travel in the process env
/// (`GEMINI_API_KEY`) through [SessionHomeContribution.environment].
///
/// Host-dependent provisioning (settings files, login terminal) is delegated
/// through [ProviderSessionHomeHost] / [ProviderLoginHost];
/// [AntigravityProviderHost] implements both in this package.
final class AntigravityProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        InteractiveCliLoginCapability,
        SessionHomeMaterializer,
        ManagedProviderCliBindingCapability {
  const AntigravityProviderCapability({
    this.sessionHomeHost,
    this.loginHost,
    this.modelsService,
    this.credentialProbe,
  });

  final ProviderSessionHomeHost? sessionHomeHost;
  final ProviderLoginHost? loginHost;

  /// Live `agy models` catalog; absent in the pre-configure registry.
  final AntigravityModelsService? modelsService;

  /// Reads the ACP token files on the host. Null in bare bootstraps.
  final Future<CredentialProbe> Function(AppProviderConfig provider)?
  credentialProbe;

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('antigravity');

  @override
  String? get defaultOfficialProviderId => 'antigravity';

  // ---- ManagedProviderCliBindingCapability ----
  /// The official row is not legacy: it is the row users sign in with, so the
  /// one-shot sweep must never reclaim it. Only the dedicated `-mp-` rows a
  /// balance & usage entry owns are swept.
  @override
  String? get sharedRowId => null;

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final template = AntigravityProviderPresets.byId(
      AntigravityProviderPresets.officialId,
    ).template;
    return template.copyWith(
      id: managedProviderId,
      name: '${template.name} ($managedProviderName)',
    );
  }

  @override
  String modelCatalogSourceKey({
    required AppProviderConfig? provider,
    required String providerId,
  }) => antigravityCliModelSourceKey;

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
  List<AppProviderPreset> get presets => AntigravityProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  // ---- ProviderModelCapability (live `agy models`, static fallback) ----
  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => [
    _AntigravityCatalogSource(modelsService),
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
  }) {
    final service = modelsService;
    if (service == null) return Future.value();
    return service.ensureLoaded(
      providerId: providerId,
      executable: executable,
      forceRefresh: forceRefresh,
    );
  }

  // ---- ProviderCredentialCapability (Google account via agy login) ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      resolveAntigravityAuthMode(provider) == AntigravityAuthMode.official;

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

  /// The ACP server keeps its own token file, so readiness can be read
  /// directly instead of guessing from the CLI's keyring entry.
  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final reader = credentialProbe;
    if (reader != null) return reader(provider);
    return CredentialProbe(
      providerId: provider.id,
      status: CredentialStatus.missing,
      credentialPath: '',
    );
  }

  /// The login dialog verifies the sign-in with `agy models` before returning,
  /// so a completed login is recorded as success here.
  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async {
    if (kind != ProviderCredentialActionKind.login) {
      return CredentialActionResult.unsupported();
    }
    return CredentialActionResult.success;
  }

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) =>
      resolveAntigravityAuthMode(provider) != AntigravityAuthMode.geminiApiKey;

  // ---- InteractiveCliLoginCapability ----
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

  // ---- CliEffortCapability (hidden until `thinking_level` is applied) ----
  //
  // The adapter exposes thinking effort as a separate `thinking_level` config
  // option; team/member/provider pickers do not write it yet, so showing them
  // would claim a no-op. Keep them hidden and the candidate list empty.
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

  /// Empty until the effort picker is exposed; model slugs no longer encode it.
  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      '';

  // ---- Session-home materialization (host) ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => sessionHomeHost!.materializeSessionHome(ctx);
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
