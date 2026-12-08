import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import '../qoder_flavor.dart';
import 'qoder_auth_store.dart';
import 'qoder_models_service.dart';

abstract final class QoderFormExtraKeys {
  const QoderFormExtraKeys._();

  static const effort = 'reasoningEffort';
}

final class _QoderCatalogSource implements ModelCatalogSource {
  const _QoderCatalogSource(this.service);

  final QoderModelsService? service;

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    final live = service?.modelIdsFor(providerId: providerId) ?? const [];
    return live;
  }
}

/// Qoder provider stack: `settings.json` in the isolated config dir.
/// v1 is account-only — no API key, no OpenAI-compatible endpoint.
///
/// Host-dependent provisioning (settings files, login terminal, form fields)
/// is delegated through [ProviderSessionHomeHost] / [ProviderLoginHost] /
/// [ProviderFormSectionHost]; [QoderProviderHost] implements all three in this
/// package.
final class QoderProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        // The ACP account catalog must be reachable from the pickers'
        // `onModelsOpened` refresh, which gates on this marker.
        RefreshableProviderModelCapability,
        InteractiveCliLoginCapability,
        ModelDisplayNameCapability,
        ModelDescriptionCapability,
        ModelCreditCapability,
        ModelContextWindowCapability,
        SessionHomeMaterializer {
  const QoderProviderCapability({
    this.sessionHomeHost,
    this.loginHost,
    this.formSectionHost,
    this.storage,
    this.modelsService,
    this.flavor = QoderFlavor.global,
  });

  // ---- ModelContextWindowCapability ----
  // The session home writes the provider's per-model `contextWindow` into
  // `settings.json`, so the compose override reaches the agent.
  @override
  bool get supportsContextWindowOverride => true;

  @override
  int? reportedContextWindow({
    required String providerId,
    required String modelId,
  }) => null;

  final AgentHomeStorage? storage;
  final ProviderSessionHomeHost? sessionHomeHost;
  final ProviderLoginHost? loginHost;
  final ProviderFormSectionHost? formSectionHost;

  /// Live account catalog; absent in the pre-configure registry (tests/args).
  final QoderModelsService? modelsService;

  /// Distribution identity (global vs CN binary/account store).
  final QoderFlavor flavor;

  QoderAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return QoderAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
      machineHome: home.home,
      namespace: flavor.authNamespace,
      useMachineFallback: flavor.allowMachineAuthFallback,
    );
  }

  @override
  AgentId get catalogCli => flavor.cli;

  @override
  String? get defaultOfficialProviderId => flavor.providerId;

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
  List<AppProviderPreset> get presets =>
      flavor.isCn ? QoderProviderPresets.cn : QoderProviderPresets.global;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  Map<String, Object?> extraFromExisting(AppProviderConfig? existing) {
    final config = existing?.config ?? const <String, Object?>{};
    return {
      QoderFormExtraKeys.effort:
          config['reasoningEffort']?.toString().trim() ?? '',
    };
  }

  @override
  Map<String, Object?> extraFromPreset(AppProviderPreset preset) {
    final config = preset.template.config;
    return {
      QoderFormExtraKeys.effort:
          config['reasoningEffort']?.toString().trim() ?? '',
    };
  }

  @override
  Map<String, Object?> buildConfig(ProviderFormInput input) {
    final config = Map<String, Object?>.from(input.config);
    final effort =
        input.extra[QoderFormExtraKeys.effort]?.toString().trim() ?? '';
    if (effort.isEmpty) {
      config.remove('reasoningEffort');
    } else {
      config['reasoningEffort'] = effort;
    }
    // `contextWindow` stays untouched: it is a legacy provider-wide default
    // read as a fallback by resolveModelContextWindow.
    return config;
  }

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) => formSectionHost!.buildExtraSection(context, props);

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => [
    _QoderCatalogSource(modelsService),
  ];

  @override
  String? modelDisplayName({
    required String providerId,
    required String modelId,
  }) {
    final live = modelsService?.modelNameFor(
      providerId: providerId,
      modelId: modelId,
    );
    if (live != null && live.trim().isNotEmpty) return live;
    return null;
  }

  @override
  String? modelDescription({
    required String providerId,
    required String modelId,
  }) {
    final live = modelsService?.modelDescriptionFor(
      providerId: providerId,
      modelId: modelId,
    );
    if (live != null && live.trim().isNotEmpty) return live;
    return null;
  }

  @override
  String? modelCreditMultiplier({
    required String providerId,
    required String modelId,
  }) {
    final live = modelsService?.modelCreditFor(
      providerId: providerId,
      modelId: modelId,
    );
    if (live != null && live.trim().isNotEmpty) return live;
    return null;
  }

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

  @override
  bool appliesTo(AppProviderConfig provider) =>
      provider.isOfficial && !Platform.isAndroid && !Platform.isIOS;

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        primary: true,
        showWhenReady: true,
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
  Future<CredentialProbe> probe(AppProviderConfig provider) async {
    final store = _authStore;
    if (store == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    final ready = await store.hasProviderAuth(provider.id);
    final path = store.providerAuthDir(provider.id);
    final stat = await store.fs.stat(path);
    return CredentialProbe(
      providerId: provider.id,
      status: ready ? CredentialStatus.ready : CredentialStatus.missing,
      credentialPath: path,
      updatedAt: stat.isDirectory ? stat.mtime : null,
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
    if (store == null) return CredentialActionResult.serviceUnavailable();
    final written = await store.writeProviderAuthFromLogin(
      providerId,
      loginConfigDir: store.loginConfigDir(providerId),
    );
    return written
        ? CredentialActionResult.success
        : CredentialActionResult.failure(
            const CredentialActionFailure(
              code: CredentialActionFailureCode.verifyFailed,
            ),
          );
  }

  @override
  List<String> get loginArguments => const ['login'];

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

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) =>
      provider.isOfficial && !Platform.isAndroid && !Platform.isIOS;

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
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) => true;

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => const [
    'auto',
    'none',
    'low',
    'medium',
    'high',
    'xhigh',
    'max',
    'ultracode',
  ];

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      '';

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
