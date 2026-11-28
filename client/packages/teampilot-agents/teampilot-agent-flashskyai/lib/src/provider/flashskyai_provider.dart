import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';

/// FlashSkyAI accepts Claude Code's `effortLevel` values.
///
/// Kept as a local copy of `ClaudeEffortCatalog` so this package does not
/// depend on the Claude package.
abstract final class FlashskyaiEffortCatalog {
  FlashskyaiEffortCatalog._();

  static const levels = <String>['low', 'medium', 'high', 'xhigh', 'max'];

  static const defaultLevel = 'high';

  static bool modelSupportsEffort(String model) {
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return true;
    if (m == 'sonnet' || m == 'opus' || m == 'haiku' || m == 'best') {
      return true;
    }
    if (m.contains('opus-4-7') ||
        m.contains('opus-4-6') ||
        m.contains('sonnet-4-6')) {
      return true;
    }
    if (m.contains('haiku')) return false;
    if (m.contains('sonnet') || m.contains('opus')) {
      return m.contains('-4');
    }
    return true;
  }

  static List<String> levelsForModel(String model) {
    if (!modelSupportsEffort(model)) return const [];
    return List<String>.from(levels);
  }
}

/// FlashSkyAI provider metadata: catalog/form/model/effort declarations.
///
/// [FlashskyaiProviderHost] extends this with live import and session-home
/// materialization; both live in this package.
base class FlashskyaiProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements ProviderCapability, ProviderLlmConfigCapability {
  const FlashskyaiProviderCapability();

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('flashskyai');

  @override
  String? get defaultOfficialProviderId => null;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) async => const ProviderCatalogSnapshot();

  // ---- ProviderDisplayCapability ----
  @override
  bool get hasModelPanel => true;
  @override
  bool get showModelCount => true;
  @override
  bool get supportsDelegate => true;
  @override
  bool get supportsOAuthCredentials => false;
  @override
  bool get usesLlmConfigJsonPreview => true;

  @override
  LlmConfig buildLlmConfig(AppProviderConfig provider) =>
      const ToolConfigGenerator().buildFlashskyaiLlmConfig(provider);

  @override
  Map<String, Object?> configWithModels(
    AppProviderConfig provider,
    Map<String, LlmModelConfig> models,
  ) => {
    ...provider.config,
    'models': {
      for (final entry in models.entries) entry.key: entry.value.toJson(),
    },
  };

  // ---- ProviderFormCapability ----
  @override
  List<AppProviderPreset> get presets => FlashskyaiProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => {'provider_type': 'openai'};

  @override
  Map<String, Object?> normalizeConfig({
    required String providerId,
    required Map<String, Object?> config,
  }) {
    final rawModels = config['models'];
    if (rawModels is! Map) return config;
    final normalizedModels = <String, Object?>{};
    for (final entry in rawModels.entries) {
      final key = entry.key.toString();
      final value = entry.value;
      if (value is Map) {
        normalizedModels[key] = {
          ...Map<String, Object?>.from(value),
          'provider': providerId,
        };
      } else {
        normalizedModels[key] = value;
      }
    }
    return {...config, 'models': normalizedModels};
  }

  @override
  String defaultApiKeyField() => 'api_key';

  // ---- ProviderModelCapability (record semantics) ----
  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => const [];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) {
    if (provider.isOfficial && provider.defaultModel.trim().isEmpty) {
      return ProviderModelPickerMode.hidden;
    }
    return ProviderModelPickerMode.catalogWithCustomEntry;
  }

  @override
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  @override
  Future<void> refreshModelCatalog({
    required String providerId,
    AppProviderConfig? provider,
    String? executable,
    bool forceRefresh = false,
  }) async {}

  // ---- Credential concept (flashskyai has none) ----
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
  }) async => CredentialActionResult.serviceUnavailable();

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

  // ---- CliEffortCapability ----
  @override
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.team;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.member;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) =>
      FlashskyaiEffortCatalog.modelSupportsEffort(model);

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => FlashskyaiEffortCatalog.levelsForModel(model);

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      FlashskyaiEffortCatalog.defaultLevel;

  // ---- Session-home constants shared with the host ----
  static const toolId = 'flashskyai';
  static const metadataFileName = '.flashskyai.json';
  static const settingsFileName = 'settings.json';
  static const configDirEnvKey = 'FLASHSKYAI_CONFIG_DIR';
  static const sessionHomeDirEnvKey = 'FLASHSKYAI_SESSION_HOME_DIR';

  static const defaultMetadata = <String, Object?>{
    'hasCompletedOnboarding': true,
    // Follow the embedded terminal's light/dark out of the box (no `/theme`),
    // resolved from the COLORFGBG we inject at launch. Seed-only: a later user
    // `/theme` choice is persisted and wins via `{...defaults, ...existing}`.
    // See ClaudeProviderCapability.defaultMetadata for the rationale.
    'theme': 'auto',
  };

  static const defaultProjectConfig = <String, Object?>{
    'hasTrustDialogAccepted': true,
    'hasCompletedProjectOnboarding': true,
    'projectOnboardingSeenCount': 1,
    'allowedTools': <Object?>[],
    'mcpServers': <String, Object?>{},
  };
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
