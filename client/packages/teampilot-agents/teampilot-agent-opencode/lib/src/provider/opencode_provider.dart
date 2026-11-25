import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../opencode_config.dart';
import '../provider_presets.dart';
import 'opencode_credential_materializer.dart';
import 'opencode_data_layout.dart';
import 'opencode_effort_catalog.dart';
import 'opencode_model_catalog.dart';
import 'opencode_model_namespace.dart';

abstract final class OpencodeFormExtraKeys {
  static const effort = 'effort';
  static const subscription = 'subscription';
}

final class _OpencodeStaticCatalogSource implements ModelCatalogSource {
  const _OpencodeStaticCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => OpencodeModelCatalog.knownModelsForProvider(
    provider != null ? opencodeStagingProviderKey(provider) : providerId,
  );
}

/// OpenCode provider metadata: catalog/form/model/effort/credential
/// declarations.
///
/// [OpencodeProviderHost] extends this with live import/models.dev catalogs,
/// the provider form's extra section and session-home materialization; both
/// live in this package.
base class OpencodeProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements ProviderCapability, RefreshableProviderModelCapability {
  const OpencodeProviderCapability();

  // ---- ProviderCatalogCapability ----
  @override
  AgentIdentityRef get catalogCli => const AgentId('opencode');

  @override
  String? get defaultOfficialProviderId => 'opencode';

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
  List<AppProviderPreset> get presets => OpencodeProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  Map<String, Object?> extraFromExisting(AppProviderConfig? existing) {
    final config = existing?.config ?? defaultConfig();
    return {
      OpencodeFormExtraKeys.effort: config['reasoningEffort']?.toString() ?? '',
      OpencodeFormExtraKeys.subscription:
          config[OpencodeProviderConfigKeys.subscription]?.toString() ?? '',
    };
  }

  @override
  Map<String, Object?> extraFromPreset(AppProviderPreset preset) => {
    OpencodeFormExtraKeys.effort:
        preset.template.config['reasoningEffort']?.toString() ?? '',
    OpencodeFormExtraKeys.subscription: opencodeSubscriptionKey(
      preset.template,
    ),
  };

  @override
  Map<String, Object?> buildConfig(ProviderFormInput input) {
    final config = Map<String, Object?>.from(input.config);
    final effort =
        input.extra[OpencodeFormExtraKeys.effort]?.toString().trim() ?? '';
    if (effort.isEmpty) {
      config.remove('reasoningEffort');
    } else {
      config['reasoningEffort'] = effort;
    }
    final subscription =
        input.extra[OpencodeFormExtraKeys.subscription]?.toString().trim() ??
        '';
    if (subscription.isEmpty) {
      config.remove(OpencodeProviderConfigKeys.subscription);
    } else {
      config[OpencodeProviderConfigKeys.subscription] = subscription;
    }
    return config;
  }

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) => const SizedBox.shrink();

  // ---- ProviderModelCapability (live models.dev) ----
  @override
  bool get supportsModelTiers => false;

  @override
  List<ProviderModelGroup> modelGroups({
    required AppProviderConfig provider,
    required String currentModel,
  }) {
    final subscription = opencodeSubscriptionKey(provider);
    if (subscription.isEmpty) return const [];
    final go = OpencodeModelCatalog.knownModelsForProvider(subscription);
    final zen = [
      for (final model in OpencodeModelCatalog.knownModelsForProvider(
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

  /// Static fallback; the host overrides with the live models.dev sources.
  @override
  List<ModelCatalogSource> get catalogSources => const [
    _OpencodeStaticCatalogSource(),
  ];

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

  // ---- ProviderCredentialCapability (catalog apiKey; no CLI login flow) ----
  @override
  bool appliesTo(AppProviderConfig provider) => false;

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => false;

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) =>
      const [];

  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async =>
      OpencodeCredentialMaterializer.probe(provider);

  @override
  Future<CredentialActionResult> execute({
    required String providerId,
    required ProviderCredentialActionKind kind,
    ProviderCredentialActionInput input = const ProviderCredentialActionInput(),
  }) async => CredentialActionResult.unsupported();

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
  }) async {
    final content = OpencodeCredentialMaterializer.authJsonContent(provider);
    if (content == null || content.trim().isEmpty) return null;
    return CredentialFile(
      relativePath: '${provider.id}/${OpencodeDataLayout.authFileName}',
      content: content,
    );
  }

  // ---- CliEffortCapability ----
  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.hidden;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.provider;

  @override
  bool isApplicable({required String model}) =>
      OpencodeEffortCatalog.modelSupportsEffort(model);

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => OpencodeEffortCatalog.levelsForModel(model);

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) {
    final fromProvider =
        provider?.config['reasoningEffort']?.toString().trim() ?? '';
    if (fromProvider.isNotEmpty) return fromProvider;
    return OpencodeEffortCatalog.defaultLevel;
  }

  // ---- Session-home constants shared with the host ----
  static const toolId = 'opencode';
  static const opencodeConfigFileName = 'opencode.json';
  static const agentsFileName = 'AGENTS.md';

  /// opencode treats `OPENCODE_CONFIG_DIR` as its config root: it loads
  /// `opencode.json` from this dir and auto-discovers `AGENTS.md` here as a
  /// global instruction. (The bare `OPENCODE` env is an internal run marker,
  /// not a path — setting it does nothing.)
  static const configDirEnv = 'OPENCODE_CONFIG_DIR';

  /// Absolute path to the session SQLite file. OpenCode reads this via
  /// `Flag.OPENCODE_DB` ([anomalyco/opencode] `packages/core/src/database/database.ts`);
  /// there is no `OPENCODE_DATA_DIR`. Default without this is
  /// `$XDG_DATA_HOME/opencode/opencode.db`.
  static const dbPathEnv = 'OPENCODE_DB';
  static const authContentEnv = 'OPENCODE_AUTH_CONTENT';

  /// Inline v2 CLI settings (`~/.config/opencode/cli.json` overlay).
  ///
  /// The TUI tab strip is stored in `$XDG_STATE_HOME/opencode/.../tui/tabs.json`
  /// and keyed by cwd, not by [dbPathEnv]. Two seats in the same workspace
  /// would otherwise share Greeting tabs. `tabs.mode=off` keeps one
  /// conversation per TeamPilot session.
  static const cliConfigContentEnv = 'OPENCODE_CLI_CONFIG_CONTENT';
  static const cliConfigContent = '{"tabs":{"mode":"off"}}';
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
