import '../opencode_config.dart';
import '../opencode_go_layer.dart';
import 'opencode_credential_materializer.dart';
import '../provider_presets.dart';
import 'opencode_auth_artifacts.dart';
import 'opencode_data_layout.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';

/// Scans the user's global OpenCode config and auth store.
abstract final class OpencodeLiveImport {
  OpencodeLiveImport._();

  static const _layout = OpencodeDataLayout();

  static Future<ProviderCatalogSnapshot> loadSnapshot(
    ProviderCatalogLoadContext context,
  ) async {
    final home = context.homeDirectory.trim();
    if (home.isEmpty) return const ProviderCatalogSnapshot();

    final authPath = _layout.authJsonPath(_layout.globalDataHome(home));
    final authRaw = await context.fs.readString(authPath);
    if (authRaw == null || authRaw.trim().isEmpty) {
      return const ProviderCatalogSnapshot();
    }

    Map<String, Object?> auth;
    try {
      final decoded = jsonDecode(authRaw);
      if (decoded is! Map) return const ProviderCatalogSnapshot();
      auth = decoded.cast<String, Object?>();
    } on Object {
      return const ProviderCatalogSnapshot();
    }

    final opencodeConfig = await _loadOpencodeConfig(context.fs, home);
    final now = context.resolvedNow();
    final providers = <AppProviderConfig>[];
    for (final entry in auth.entries) {
      final id = sanitizeImportedProviderId(entry.key);
      if (id.isEmpty) continue;
      if (!OpencodeAuthArtifacts.entryIndicatesReady(auth, id)) continue;
      providers.add(
        _providerFromAuthEntry(
          id: id,
          entry: entry.value,
          opencodeConfig: opencodeConfig,
          now: now,
        ),
      );
    }
    if (providers.isEmpty) return const ProviderCatalogSnapshot();
    return ProviderCatalogSnapshot(
      providers: providers,
      sources: const ['live'],
    );
  }

  static Future<Map<String, Object?>> _loadOpencodeConfig(
    AgentFileSystem fs,
    String home,
  ) async {
    final configPath = _layout.opencodeConfigPath(
      _layout.globalConfigHome(home),
    );
    final raw = await fs.readString(configPath);
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return decoded.cast<String, Object?>();
    } on Object {
      return const {};
    }
  }

  static AppProviderConfig _providerFromAuthEntry({
    required String id,
    required Object? entry,
    required Map<String, Object?> opencodeConfig,
    required int now,
  }) {
    final preset = OpencodeProviderPresets.byId(id);
    final providerConfig = _providerConfigSection(opencodeConfig, id);
    final baseUrl = _readBaseUrl(providerConfig);
    final importedModel = _defaultModelForProvider(id, opencodeConfig);
    final presetConfig = preset?.template.config ?? const {};
    var config = _buildConfig(providerConfig, presetConfig);
    final catalogFields =
        OpencodeCredentialMaterializer.catalogFieldsFromAuthEntry(
          providerId: id,
          entry: entry,
          existingConfig: config,
        );
    if (catalogFields != null) config = catalogFields.configPatch;

    // A global `opencode-go` auth entry is the Go subscription layer of the
    // merged OpenCode row; keep the id stable and record the binding instead.
    final isGo = OpencodeGoLayer.isNamespace(id);
    if (isGo) {
      config = {
        ...config,
        OpencodeProviderConfigKeys.subscription: OpencodeGoLayer.namespace,
        'npm': OpencodeGoLayer.npm,
      };
    }

    if (preset != null) {
      final presetBaseUrl = preset.template.baseUrl.trim();
      final resolvedBaseUrl = baseUrl.isNotEmpty
          ? baseUrl
          : (isGo ? OpencodeGoLayer.baseUrl : presetBaseUrl);
      return preset.template.copyWith(
        apiKey: catalogFields?.apiKey ?? '',
        baseUrl: resolvedBaseUrl,
        config: _withImportedModel(config, importedModel),
        createdAt: now,
        updatedAt: now,
      );
    }

    final authMap = entry is Map ? entry.cast<String, Object?>() : const {};
    final type = authMap['type']?.toString().trim() ?? '';
    return AppProviderConfig(
      id: id,
      cli: AgentId('opencode'),
      name: _readProviderName(providerConfig, id),
      category: type == 'oauth'
          ? AppProviderCategory.official
          : AppProviderCategory.custom,
      baseUrl: baseUrl,
      config: _withImportedModel(config, importedModel),
      apiKey: catalogFields?.apiKey ?? '',
      createdAt: now,
      updatedAt: now,
    );
  }

  static Map<String, Object?> _providerConfigSection(
    Map<String, Object?> opencodeConfig,
    String id,
  ) {
    final providers = opencodeConfig[opencodeProvidersKey];
    if (providers is! Map) return const {};
    final entry = providers[id];
    if (entry is! Map) return const {};
    return entry.cast<String, Object?>();
  }

  static String _readProviderName(
    Map<String, Object?> providerConfig,
    String id,
  ) {
    final name = providerConfig['name']?.toString().trim() ?? '';
    return name.isNotEmpty ? name : id;
  }

  static String _readBaseUrl(Map<String, Object?> providerConfig) {
    final settings = providerConfig['settings'];
    if (settings is! Map) return '';
    final map = settings.cast<String, Object?>();
    return (map['baseURL'] ?? map['baseUrl'] ?? '').toString().trim();
  }

  static Map<String, Object?> _withImportedModel(
    Map<String, Object?> config,
    String model,
  ) {
    if (model.isEmpty) return config;
    final models = <String, Object?>{
      ...((config['models'] as Map?)?.cast<String, Object?>() ??
          const <String, Object?>{}),
    };
    models.putIfAbsent(
      model,
      () => <String, Object?>{'name': model, 'model': model, 'enabled': true},
    );
    return {...config, 'models': models};
  }

  static String _defaultModelForProvider(
    String providerId,
    Map<String, Object?> opencodeConfig,
  ) {
    final model = opencodeConfig['model']?.toString().trim() ?? '';
    if (!model.contains('/')) return '';
    final slash = model.indexOf('/');
    final provider = model.substring(0, slash).trim();
    if (provider != providerId) return '';
    return model.substring(slash + 1).trim();
  }

  static Map<String, Object?> _buildConfig(
    Map<String, Object?> providerConfig,
    Map<String, Object?> presetConfig,
  ) {
    final config = <String, Object?>{...presetConfig};
    final packageName = providerConfig['package']?.toString().trim() ?? '';
    if (packageName.isNotEmpty) config['npm'] = packageName;
    return config;
  }
}
