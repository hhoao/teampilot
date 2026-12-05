import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';

/// Cursor provider metadata: catalog/form/credential/effort declarations.
///
/// [CursorProviderHost] extends this with live import/catalogs, credentials
/// and session-home materialization; both live in this package.
base class CursorProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        ManagedProviderCliBindingCapability {
  const CursorProviderCapability();

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('cursor');

  @override
  String? get defaultOfficialProviderId => null;

  @override
  String? get sharedRowId => 'cursor-account';

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final preset = CursorProviderPresets.byId('cursor-account')!.template;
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
  List<AppProviderPreset> get presets => CursorProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  // ---- ProviderModelCapability ----
  @override
  bool get supportsModelTiers => false;

  /// No static catalog: Cursor's ids come from `cursor-agent models`.
  @override
  List<ModelCatalogSource> get catalogSources => const [];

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
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  // ---- ProviderCredentialCapability ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      provider.cli == const AgentId('cursor') && provider.isOfficial;

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => appliesTo(provider);

  @override
  String normalizeCredentialImportPath({
    required ProviderCredentialActionKind kind,
    required String path,
  }) {
    if (kind != ProviderCredentialActionKind.importDirectory) return path;
    // Keep the user's spelling: an imported path may name a remote POSIX
    // plane even when the control plane is Windows.
    final ctx = pathContextForDataRoot(path);
    if (_isConfigCursorDir(ctx, path) || _isWindowsCursorAuthDir(ctx, path)) {
      return ctx.join(path, 'auth.json');
    }
    if (ctx.basename(path) == 'auth.json') return path;
    if (ctx.basename(path) == 'cli-config.json') return ctx.dirname(path);
    if (ctx.basename(path) == '.cursor') return path;
    return ctx.join(path, '.cursor');
  }

  bool _isConfigCursorDir(p.Context ctx, String path) {
    if (ctx.basename(path) != 'cursor') return false;
    return ctx.basename(ctx.dirname(path)) == '.config';
  }

  bool _isWindowsCursorAuthDir(p.Context ctx, String path) {
    if (ctx.basename(path) != 'Cursor') return false;
    return ctx.basename(ctx.dirname(path)) == 'Roaming';
  }

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        labelArgs: {'loginName': 'Cursor'},
        primary: true,
        showWhenReady: false,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
        labelArgs: {'path': '~/.cursor'},
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importDirectory,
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

  // ---- CliEffortCapability (not supported) ----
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

  static const toolId = 'cursor';
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
