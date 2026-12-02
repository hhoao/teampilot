import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider_presets.dart';
import 'copilot_settings.dart';

/// Static fallback catalog. Copilot's live list comes from `/model` on an
/// authenticated CLI; the picker also accepts a custom id.
abstract final class CopilotModelCatalog {
  const CopilotModelCatalog._();

  static const knownModels = <String>[
    'gpt-5.3-codex',
    'gpt-6-astra',
    'claude-haiku-4.5',
    'auto',
  ];
}

final class _CopilotCatalogSource implements ModelCatalogSource {
  const _CopilotCatalogSource();

  @override
  List<String> modelsFor({
    required AppProviderConfig? provider,
    required String providerId,
  }) => CopilotModelCatalog.knownModels;
}

/// Official GitHub login plus an OpenAI-compatible BYOK row.
///
/// Session homes set `COPILOT_HOME` and write `settings.json`. A custom
/// provider with an API key and base URL also writes `providers.json`.
final class CopilotProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        ManagedProviderCliBindingCapability,
        SessionHomeMaterializer {
  const CopilotProviderCapability({this.catalog});

  final AppProviderCatalog? catalog;

  static const homeEnvKey = 'COPILOT_HOME';
  static const modelEnvKey = 'COPILOT_MODEL';
  static const providersConfigEnvKey = 'COPILOT_PROVIDERS_CONFIG';

  @override
  AgentId get catalogCli => const AgentId('copilot');

  @override
  String? get defaultOfficialProviderId => 'github';

  @override
  String? get sharedRowId => null;

  @override
  AppProviderConfig rowTemplate({
    required String managedProviderId,
    required String managedProviderName,
  }) {
    final preset = CopilotProviderPresets.byId('github')!.template;
    return preset.copyWith(
      id: managedProviderId,
      name: '${preset.name} ($managedProviderName)',
    );
  }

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
  List<AppProviderPreset> get presets => CopilotProviderPresets.all;

  @override
  Map<String, Object?> defaultConfig() => const {};

  @override
  String defaultApiKeyField() => 'api_key';

  @override
  bool get supportsModelTiers => false;

  @override
  List<ModelCatalogSource> get catalogSources => const [
    _CopilotCatalogSource(),
  ];

  @override
  ProviderModelPickerMode pickerMode(AppProviderConfig provider) =>
      ProviderModelPickerMode.catalogWithCustomEntry;

  @override
  Listenable get catalogUpdates => _emptyCatalogUpdates;

  static final Listenable _emptyCatalogUpdates = ChangeNotifier();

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
  }) => copilotEffortLevels;

  @override
  String defaultEffort({required String model, AppProviderConfig? provider}) =>
      '';

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('copilot').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    final environment = <String, String>{homeEnvKey: configDir};

    final provider = await _resolveProvider(ctx);
    final requested = ctx.member?.model.trim().isNotEmpty == true
        ? ctx.member!.model.trim()
        : (provider?.defaultModel.trim() ?? '');
    final model = copilotLaunchModel(model: requested, provider: provider);
    final effort = copilotEffort(
      ctx.member?.effort.trim().isNotEmpty == true
          ? ctx.member!.effort
          : (ctx.team?.effortForCli(const AgentId('copilot')) ?? ''),
    );
    if (model.isNotEmpty) environment[modelEnvKey] = model;

    final byok = provider == null ? null : copilotByokDocument(provider);
    if (byok != null) {
      final providersPath = delegate.joinWork(configDir, 'providers.json');
      await delegate.writeSettingsFile(
        providersPath,
        byok,
        tool: 'copilot',
        teamId: ctx.team?.id,
        workspaceId: ctx.workspaceId,
      );
      environment[providersConfigEnvKey] = providersPath;
    }

    final settings = copilotSettingsDocument(model: model, effort: effort);
    if (settings.isNotEmpty) {
      final settingsPath = delegate.joinWork(configDir, 'settings.json');
      final existing = Map<String, Object?>.of(
        await delegate.readSettingsFile(settingsPath),
      );
      existing.addAll(settings);
      await delegate.writeSettingsFile(
        settingsPath,
        existing,
        tool: 'copilot',
        teamId: ctx.team?.id,
        workspaceId: ctx.workspaceId,
      );
    }
    return SessionHomeContribution(environment: environment);
  }

  Future<AppProviderConfig?> _resolveProvider(SessionHomeContext ctx) async {
    final catalog = this.catalog;
    if (catalog == null) return null;
    final id = (ctx.member?.provider ?? ctx.resolvedProviderId ?? '').trim();
    if (id.isEmpty) return null;
    return catalog.findById(const AgentId('copilot'), id);
  }
}
