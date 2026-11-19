import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../../../models/app_provider_config.dart';
import '../../../../models/credential_action_result.dart';
import '../../../../models/credential_probe.dart';
import '../../../../widgets/home_storage_scope.dart';
import '../../../io/filesystem.dart';
import '../../../provider/credential_binding.dart';
import '../../../provider/passthrough_provider_form_capability.dart';
import '../../../remote/remote_credential_materializer.dart';
import '../../../remote/remote_profile_context.dart';
import '../../../ssh/ssh_client_factory.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/interactive_login_capability.dart';
import '../../registry/capabilities/provider_capability.dart';
import '../provider/antigravity_login_dialog.dart';
import '../provider/antigravity_model_catalog.dart';
import '../provider/antigravity_models_service.dart';
import '../provider/antigravity_remote_login_dialog.dart';
import '../provider/antigravity_provider_settings_resolver.dart';
import '../provider_presets.dart';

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
    return AntigravityModelCatalog.modelsFor(
      provider: provider,
      providerId: providerId,
    );
  }
}

/// How a provider row authenticates against the Antigravity ACP adapter.
///
/// The adapter reads `auth.type` from `settings.json`; only the API-key row
/// also needs `modelProvider: gemini` in the CLI settings.
enum _AntigravityAuthMode {
  /// `oauth-personal`: the account signs in through `agy` and lives in the OS
  /// keyring (shared by every official row).
  official('oauth-personal'),

  /// `gemini-api-key`: `GEMINI_API_KEY` in the process env, never on disk.
  geminiApiKey('gemini-api-key'),

  /// `agent-platform`: Application Default Credentials from the host.
  adc('agent-platform');

  const _AntigravityAuthMode(this.authType);

  final String authType;

  static _AntigravityAuthMode? fromConfig(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    for (final mode in values) {
      if (value == mode.authType) return mode;
    }
    return switch (value) {
      'oauth' || 'google' => official,
      'gemini' || 'api-key' || 'api_key' => geminiApiKey,
      'adc' || 'vertex' => adc,
      _ => null,
    };
  }
}

/// Config key presets/forms use to pin the auth mode explicitly.
const _authModeConfigKey = 'authMode';

/// Antigravity provider stack: static model catalog, `agy` interactive login
/// for the official Google account, and per-session settings files under the
/// isolated `HOME` that [AntigravityAcpCapability] launches the adapter with.
///
/// API keys never reach `settings.json`; they travel in the process env
/// (`GEMINI_API_KEY`) through [SessionHomeContribution.environment].
final class AntigravityProviderCapability extends CatalogModelCapability
    with PassthroughProviderFormDefaults
    implements
        ProviderCapability,
        RefreshableProviderModelCapability,
        InteractiveCliLoginCapability {
  const AntigravityProviderCapability({this.storage, this.modelsService});

  /// Home control-plane storage injected at registry construction; required to
  /// read the provider catalog and to host the login terminal.
  final HomeStorage? storage;

  /// Live `agy models` catalog; absent in the pre-configure registry.
  final AntigravityModelsService? modelsService;

  static const _modelProviderApiKey = 'gemini';

  // ---- ProviderCatalogCapability ----
  @override
  AgentIdentityRef get catalogCli => const AgentId('antigravity');

  @override
  String? get defaultOfficialProviderId => 'antigravity';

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
      _resolveAuthMode(provider) == _AntigravityAuthMode.official;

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

  /// The OAuth token lives in the OS keyring, which TeamPilot cannot read
  /// without running the CLI, so readiness is reported as missing and the
  /// login action stays available.
  @override
  Future<CredentialProbe> probe(AppProviderConfig provider) async =>
      CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );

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
      _resolveAuthMode(provider) != _AntigravityAuthMode.geminiApiKey;

  // ---- InteractiveCliLoginCapability ----
  @override
  String get loginExecutableName => 'agy';

  @override
  List<String> get loginArguments => const [];

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final profile = remoteSshProfileFromContext(context);
    if (profile != null) {
      return AntigravityRemoteLoginDialog(
        provider: provider,
        executable: executable,
        profile: profile,
        factory: context.read<SshClientFactory>(),
      );
    }
    return AntigravityLoginDialog(
      provider: provider,
      executable: executable,
      storage: storage ?? homeStorageOf(context),
    );
  }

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

  // ---- Session-home materialization ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
    final fs = paths.fs;
    final pc = paths.pathContext;
    final toolDir = paths.sessionToolDir(
      ctx.workspaceId,
      ctx.sessionId,
      const AgentId('antigravity').value,
      memberId: ctx.memberId,
    );
    final home = pc.join(toolDir, 'home');
    final cliDir = pc.join(home, '.gemini', 'antigravity-cli');
    final acpDir = pc.join(home, '.gemini', 'antigravity-acp');
    await fs.ensureDir(cliDir);
    await fs.ensureDir(acpDir);

    final provider = await _resolveLaunchProvider(ctx);
    final authMode = _resolveAuthMode(provider);
    final model = _resolveModel(ctx, provider);

    await _mergeJson(
      fs,
      pc.join(cliDir, 'settings.json'),
      {
        if (model.isNotEmpty) 'model': model,
        if (authMode == _AntigravityAuthMode.geminiApiKey)
          'modelProvider': _modelProviderApiKey,
      },
      remove: [
        if (authMode != _AntigravityAuthMode.geminiApiKey) 'modelProvider',
      ],
    );
    await _mergeJson(fs, pc.join(acpDir, 'settings.json'), {
      'auth': {'type': authMode.authType},
    });

    // The lifecycle derives `memberConfigDir` from `HOME` first. Member-scoped
    // settings live under the member tool dir, so hand the same path back when
    // the launch is member-scoped; without it a member ACP runtime would fall
    // back to the non-member `sessionToolDir` and miss these files. The ACP
    // capability still rewrites `HOME` to `<toolDir>/home` at spawn.
    final environment = <String, String>{
      ..._authEnv(provider, authMode),
      // The ACP capability copies baseEnv into the adapter spawn, so the
      // selected model reaches `agy_acp_server` even though the adapter owns
      // its own settings file.
      if (model.isNotEmpty) 'AGY_ACP_DEFAULT_MODEL': model,
      if (ctx.memberId != null && ctx.memberId!.trim().isNotEmpty)
        'HOME': toolDir,
    };
    return SessionHomeContribution(environment: environment);
  }

  /// Explicit `config.authMode` wins; otherwise the row shape decides:
  /// official (flag or category) → Google account, cloud-provider rows → ADC,
  /// the rest → API key.
  _AntigravityAuthMode _resolveAuthMode(AppProviderConfig? provider) {
    if (provider == null) return _AntigravityAuthMode.official;
    final configured = _AntigravityAuthMode.fromConfig(
      provider.config[_authModeConfigKey],
    );
    if (configured != null) return configured;
    if (provider.isOfficial ||
        provider.category == AppProviderCategory.official) {
      return _AntigravityAuthMode.official;
    }
    if (provider.category == AppProviderCategory.cloudProvider) {
      return _AntigravityAuthMode.adc;
    }
    final id = provider.id.toLowerCase();
    if (id.contains('adc') ||
        id.contains('agent-platform') ||
        id.contains('vertex')) {
      return _AntigravityAuthMode.adc;
    }
    return _AntigravityAuthMode.geminiApiKey;
  }

  /// Google-account rows need nothing; API keys travel in the process env and
  /// ADC turns on the adapter's `agent-platform` path.
  Map<String, String> _authEnv(
    AppProviderConfig? provider,
    _AntigravityAuthMode authMode,
  ) {
    final p = provider;
    if (p == null) return const {};
    return switch (authMode) {
      _AntigravityAuthMode.official => const {},
      _AntigravityAuthMode.geminiApiKey => {
        if (p.apiKey.trim().isNotEmpty) 'GEMINI_API_KEY': p.apiKey.trim(),
        if (p.baseUrl.trim().isNotEmpty)
          'GOOGLE_GEMINI_BASE_URL': p.baseUrl.trim(),
      },
      _AntigravityAuthMode.adc => {
        'AGY_ADC_AUTH': 'true',
        if (_configText(p, 'project').isNotEmpty)
          'GOOGLE_CLOUD_PROJECT': _configText(p, 'project'),
        if (_configText(p, 'location').isNotEmpty)
          'GOOGLE_CLOUD_LOCATION': _configText(p, 'location'),
      },
    };
  }

  String _configText(AppProviderConfig provider, String key) =>
      provider.config[key]?.toString().trim() ?? '';

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final home = storage;
    if (home == null) return null;
    final resolver = AntigravityProviderSettingsResolver(
      basePath: ctx.catalog.basePath,
      fs: ctx.catalog.fs,
      storage: home,
    );
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final fromMember = ctx.member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final provider = await resolver.findById(fromMember);
      if (provider != null) return provider;
    }
    final official = ctx.resolvedProviderId?.trim().isNotEmpty == true
        ? ctx.resolvedProviderId
        : defaultOfficialProviderId;
    final byId = await resolver.findById(official);
    if (byId != null) return byId;
    return resolver.resolveSole();
  }

  String _resolveModel(SessionHomeContext ctx, AppProviderConfig? provider) {
    final fromMember = ctx.member?.model.trim() ?? '';
    if (fromMember.isNotEmpty) {
      return AntigravityModelCatalog.collapse(fromMember);
    }
    final fromPreset = ctx.preset?.model.trim() ?? '';
    if (fromPreset.isNotEmpty) {
      return AntigravityModelCatalog.collapse(fromPreset);
    }
    // No model chosen anywhere → leave settings.model untouched so the CLI's
    // own default applies.
    return AntigravityModelCatalog.collapse(
      provider?.defaultModel.trim() ?? '',
    );
  }
}

/// Merges [patch] into the JSON object at [path], keeping unknown keys. Nested
/// maps merge recursively so `auth.type` does not drop sibling `auth` keys.
/// [remove] deletes top-level keys the patch no longer owns.
Future<void> _mergeJson(
  AgentWritableFileSystem fs,
  String path,
  Map<String, Object?> patch, {
  Iterable<String> remove = const [],
}) async {
  final existingText = await fs.readString(path);
  final existing = existingText == null || existingText.trim().isEmpty
      ? <String, Object?>{}
      : (jsonDecode(existingText) as Map).cast<String, Object?>();
  final merged = _deepMerge(existing, patch);
  for (final key in remove) {
    merged.remove(key);
  }
  await fs.ensureDir(fs.pathContext.dirname(path));
  await fs.atomicWrite(
    path,
    const JsonEncoder.withIndent('  ').convert(merged),
  );
}

Map<String, Object?> _deepMerge(
  Map<String, Object?> base,
  Map<String, Object?> patch,
) {
  final out = <String, Object?>{...base};
  patch.forEach((key, value) {
    final current = out[key];
    if (current is Map && value is Map) {
      out[key] = _deepMerge(
        current.cast<String, Object?>(),
        value.cast<String, Object?>(),
      );
    } else {
      out[key] = value;
    }
  });
  return out;
}

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
