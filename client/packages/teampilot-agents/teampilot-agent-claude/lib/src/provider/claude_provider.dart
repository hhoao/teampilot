import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import '../widgets/claude_credential_binding_field.dart';
import 'claude_effort_catalog.dart';
import 'claude_model_catalog.dart';
import 'claude_official_provider.dart';

const _apiKeyFields = ['ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY'];

/// Claude's built-in official aliases + frontier model ids, used by the
/// pre-configure registry and as the host's offline fallback.
final class _ClaudeStaticCatalogSource implements ModelCatalogSource {
  const _ClaudeStaticCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => ClaudeModelCatalog.knownModelsForProviderId(
    providerId,
    provider: provider,
  );
}

/// Claude provider metadata: catalog/form/model/effort/credential declarations.
///
/// [ClaudeProviderHost] extends this with live import, API/CLI catalogs,
/// credential actions, form fields and session-home materialization; both live
/// in this package.
base class ClaudeProviderCapability extends CatalogModelCapability
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        ManagedProviderCliBindingCapability {
  const ClaudeProviderCapability();

  // ---- ProviderCatalogCapability ----
  @override
  AgentId get catalogCli => const AgentId('claude');

  @override
  String? get defaultOfficialProviderId => null;

  @override
  String? get sharedRowId => 'claude-official';

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) => ClaudeProviderPresets.byId('claude-official')!.template.copyWith(
    id: managedProviderId,
    name:
        '${ClaudeProviderPresets.byId('claude-official')!.template.name} ($managedProviderName)',
  );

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
  bool get supportsDelegate => true;
  @override
  bool get supportsOAuthCredentials => true;
  @override
  bool get usesLlmConfigJsonPreview => false;

  // ---- ProviderFormCapability ----
  @override
  List<AppProviderPreset> get presets => ClaudeProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => {'env': <String, Object?>{}};

  @override
  String defaultApiKeyField() => 'ANTHROPIC_AUTH_TOKEN';

  @override
  String normalizeApiKeyField(String? raw) {
    final value = raw?.trim() ?? '';
    return _apiKeyFields.contains(value) ? value : defaultApiKeyField();
  }

  @override
  Map<String, Object?> configForCliSwitch() => defaultConfig();

  @override
  Map<String, Object?> extraFromExisting(AppProviderConfig? existing) {
    final config = existing?.config ?? defaultConfig();
    return _extraFromConfig(config);
  }

  @override
  Map<String, Object?> extraFromPreset(AppProviderPreset preset) =>
      _extraFromConfig(preset.template.config);

  @override
  Map<String, Object?> buildConfig(ProviderFormInput input) {
    // Endpoint, credential field, and model live on the canonical top-level
    // fields (baseUrl / apiKeyField / defaultModel) and are materialized at
    // launch — the form never freezes derived env into the record here.
    return Map<String, Object?>.from(input.config);
  }

  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) => const SizedBox.shrink();

  Map<String, Object?> _extraFromConfig(Map<String, Object?> config) =>
      const {};

  // ---- ProviderModelCapability ----
  @override
  bool get supportsModelTiers => true;

  @override
  List<ModelCatalogSource> get catalogSources => const [
    _ClaudeStaticCatalogSource(),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) {
    if (provider.cli != const AgentId('claude')) {
      return ProviderModelPickerMode.hidden;
    }
    return ProviderModelPickerMode.catalogWithCustomEntry;
  }

  @override
  String defaultModel({
    required AppProviderConfig? provider,
    required String providerId,
  }) {
    if (provider != null && isOfficialClaudeProvider(provider)) {
      final fromProvider = provider.defaultModel.trim();
      if (fromProvider.isNotEmpty) return fromProvider;
      return ClaudeModelCatalog.defaultOfficialAlias;
    }
    return resolveDefaultProviderModel(
      this,
      provider: provider,
      providerId: providerId,
    );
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

  // ---- ProviderCredentialCapability + CredentialBindingCapability ----
  @override
  bool appliesTo(AppProviderConfig provider) =>
      isOfficialClaudeProvider(provider);

  @override
  bool hidesApiKeyFields(AppProviderConfig provider) => appliesTo(provider);

  @override
  List<ProviderCredentialActionSpec> actionsFor(AppProviderConfig provider) {
    if (!appliesTo(provider)) return const [];
    return const [
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.login,
        labelArgs: {'loginName': 'Claude'},
        primary: true,
        showWhenReady: false,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importGlobal,
        labelArgs: {'path': '~/.claude'},
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.importFile,
      ),
      ProviderCredentialActionSpec(
        kind: ProviderCredentialActionKind.revoke,
        showWhenReady: true,
      ),
    ];
  }

  @override
  String get credentialSectionTitleKey => 'claude.officialCredentialsTitle';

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
  bool get supportsCredentialBinding => true;

  @override
  String get credentialBindingDirectory => '.claude';

  @override
  CredentialBindingKind defaultBinding(AppProviderConfig provider) =>
      isOfficialClaudeProvider(provider)
      ? CredentialBindingKind.linked
      : CredentialBindingKind.isolated;

  @override
  Map<String, Object?> withBinding(
    Map<String, Object?> config,
    CredentialBindingKind binding,
  ) => withCredentialBinding(config, binding);

  @override
  Widget buildCredentialBindingSection(
    BuildContext context,
    ProviderCredentialBindingSectionProps props,
  ) => ClaudeCredentialBindingField(
    value: props.value,
    title: props.title,
    linkedLabel: props.linkedLabel,
    isolatedLabel: props.isolatedLabel,
    linkedHint: props.linkedHint,
    isolatedHint: props.isolatedHint,
    onChanged: props.onChanged,
  );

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
  EffortPickerPlacement teamPickerPlacement() => EffortPickerPlacement.team;

  @override
  EffortPickerPlacement memberPickerPlacement({AppProviderConfig? provider}) =>
      EffortPickerPlacement.member;

  @override
  EffortPickerPlacement providerPickerPlacement(AppProviderConfig provider) =>
      EffortPickerPlacement.hidden;

  @override
  bool isApplicable({required String model}) =>
      ClaudeEffortCatalog.modelSupportsEffort(model);

  @override
  List<String> effortCandidates({
    required String model,
    AppProviderConfig? provider,
  }) => ClaudeEffortCatalog.levelsForModel(model);

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      ClaudeEffortCatalog.defaultLevel;

  // ---- Session-home constants shared with the host ----
  static const toolId = 'claude';
  static const metadataFileName = '.claude.json';
  static const settingsFileEnvKey = 'TEAMPILOT_CLAUDE_SETTINGS_FILE';

  @override
  String? get launchSettingsFileEnvKey => settingsFileEnvKey;

  /// MCP 工具调用超时(毫秒)。team-bus 的 `wait_for_message` 是长阻塞工具,
  /// claude 默认的工具超时会在几分钟后掐断它(progress notification 不续命,
  /// 见 MCP SDK `resetTimeoutOnProgress` 默认 false)。设大到 24h 让 claude 不
  /// 主动超时,对齐 codex 的 `tool_timeout_sec`(那边单位是秒:86400)。
  static const busToolTimeoutMs = 86400000; // 24h，单位 ms

  static const defaultMetadata = <String, Object?>{
    'hasCompletedOnboarding': true,
    // Follow the embedded terminal's light/dark instead of Claude's built-in
    // 'dark' default, so a session is themed out of the box (no `/theme`). The
    // CLI resolves 'auto' from the COLORFGBG we inject at launch
    // (see PtyLaunchEnvironment.applyColorScheme). Seed-only: a later user
    // `/theme` choice is written to the file and wins via `{...defaults, ...existing}`.
    'theme': 'auto',
  };

  static const defaultProjectConfig = <String, Object?>{
    'hasTrustDialogAccepted': true,
    'hasCompletedProjectOnboarding': true,
    'projectOnboardingSeenCount': 1,
    'hasClaudeMdExternalIncludesApproved': true,
    'hasClaudeMdExternalIncludesWarningShown': true,
    'allowedTools': <Object?>[],
    'mcpServers': <String, Object?>{},
  };

  /// Matches Claude Code `normalizeApiKeyForConfig` (last 20 chars).
  static String normalizeCustomApiKeySuffix(String apiKey) {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 20) return trimmed;
    return trimmed.substring(trimmed.length - 20);
  }

  static Map<String, Object?> mergeApprovedCustomApiKeyMetadata(
    Map<String, Object?> metadata,
    String apiKey,
  ) {
    final suffix = normalizeCustomApiKeySuffix(apiKey);
    if (suffix.isEmpty) return metadata;

    final responses = Map<String, Object?>.from(
      (metadata['customApiKeyResponses'] as Map?)?.cast<String, Object?>() ??
          const {},
    );
    final approved = List<Object?>.from(
      (responses['approved'] as List?) ?? const <Object?>[],
    );
    if (!approved.contains(suffix)) {
      approved.add(suffix);
    }
    responses['approved'] = approved;
    responses.putIfAbsent('rejected', () => <Object?>[]);

    return {...metadata, 'customApiKeyResponses': responses};
  }
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
