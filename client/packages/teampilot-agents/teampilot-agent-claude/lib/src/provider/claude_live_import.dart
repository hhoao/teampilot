import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';

import 'package:teampilot_common/agent_id.dart';
import 'claude_cc_switch_import.dart';
import 'claude_official_provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'claude_cc_switch_import.dart';
import 'claude_official_provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Scans `~/.claude` settings profiles and CC Switch rows.
abstract final class ClaudeLiveImport {
  ClaudeLiveImport._();

  static Future<ProviderCatalogSnapshot> loadSnapshot(
    ProviderCatalogLoadContext context, {
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
  }) async {
    const importer = ClaudeCcSwitchImport();
    final runtime = await importer.loadRuntime(
      fs: context.fs,
      home: context.homeDirectory,
    );
    final byId = <String, AppProviderConfig>{};
    final sources = <String>{};
    final now = context.resolvedNow();

    if (runtime.hasLive) {
      byId['default'] = importer.buildLiveDefaultProvider(runtime, now);
      sources.add('live');
    }
    for (final provider in await _loadExtraProfiles(
      context.fs,
      context.homeDirectory,
      now,
      environment,
    )) {
      byId[provider.id] = provider;
      sources.add('live');
    }
    for (final row in await importer.loadCatalog(
      fs: context.fs,
      home: context.homeDirectory,
    )) {
      byId[row.id] = importer.buildCatalogProvider(
        row: row,
        runtime: runtime,
        now: now,
      );
      sources.add('cc-switch');
    }

    return ProviderCatalogSnapshot(
      providers: byId.values.toList(),
      sources: sources.toList(),
    );
  }

  static Future<List<AppProviderConfig>> _loadExtraProfiles(
    AgentFileSystem fs,
    String homeDirectory,
    int now,
    AgentHostEnvironment environment,
  ) async {
    final home = homeDirectory.trim();
    if (home.isEmpty) return const [];

    final ctx = fs.pathContext;
    final dirPath = ctx.join(home, '.claude');
    if (!(await fs.stat(dirPath)).isDirectory) return const [];

    final files = <_NamedFile>[];
    for (final entry in await fs.listDir(dirPath)) {
      if (entry.isDirectory) continue;
      final name = entry.name;
      if (!name.startsWith('settings-') || !name.endsWith('.json')) continue;
      final base = name.substring(
        'settings-'.length,
        name.length - '.json'.length,
      );
      files.add(
        _NamedFile(sanitizeImportedProviderId(base), ctx.join(dirPath, name)),
      );
    }

    final providers = <AppProviderConfig>[];
    for (final named in files) {
      final config = await _readJsonObject(fs, named.path, environment);
      if (config == null || named.id.isEmpty) continue;
      providers.add(providerFromSettings(named.id, config, now));
    }
    return providers;
  }

  static AppProviderConfig providerFromSettings(
    String id,
    Map<String, Object?> config,
    int now, {
    String? name,
    AppProviderCategory category = AppProviderCategory.custom,
    String websiteUrl = '',
    String notes = '',
    String icon = '',
    String iconColor = '',
    int createdAt = 0,
    Map<String, Object?>? meta,
  }) {
    final env = _stringMap(config['env']);
    final apiKey =
        env['ANTHROPIC_AUTH_TOKEN'] ?? env['ANTHROPIC_API_KEY'] ?? '';
    final apiKeyField = env.containsKey('ANTHROPIC_AUTH_TOKEN')
        ? 'ANTHROPIC_AUTH_TOKEN'
        : 'ANTHROPIC_API_KEY';
    final baseUrl = env['ANTHROPIC_BASE_URL'] ?? '';
    final importedModel =
        env['ANTHROPIC_MODEL'] ??
        env['ANTHROPIC_DEFAULT_SONNET_MODEL'] ??
        env['ANTHROPIC_DEFAULT_OPUS_MODEL'] ??
        env['ANTHROPIC_DEFAULT_HAIKU_MODEL'] ??
        '';
    final resolvedCategory =
        category == AppProviderCategory.custom &&
            isOfficialClaudeSettings(config)
        ? AppProviderCategory.official
        : category;
    final resolvedMeta = meta ?? _mapFrom(config['meta']) ?? const {};
    return AppProviderConfig(
      id: id,
      cli: AgentId('claude'),
      name: (name?.trim().isNotEmpty ?? false) ? name!.trim() : id,
      websiteUrl: websiteUrl,
      notes: notes,
      category: resolvedCategory,
      apiKey: apiKey,
      apiKeyField: config['api_key_field']?.toString() ?? apiKeyField,
      baseUrl: baseUrl,
      icon: icon,
      iconColor: iconColor,
      isOfficial: resolvedCategory == AppProviderCategory.official,
      config: {
        ...config,
        if (resolvedCategory == AppProviderCategory.official)
          credentialBindingConfigKey: CredentialBindingKind.linked.value,
        if (resolvedMeta.isNotEmpty) 'meta': resolvedMeta,
        if (importedModel.trim().isNotEmpty)
          'models': {
            importedModel.trim(): {
              'name': importedModel.trim(),
              'model': importedModel.trim(),
              'enabled': true,
            },
          },
      },
      createdAt: createdAt > 0 ? createdAt : now,
      updatedAt: now,
    );
  }
}

Future<Map<String, Object?>?> _readJsonObject(
  AgentFileSystem fs,
  String path,
  AgentHostEnvironment environment,
) async {
  try {
    final content = await fs.readString(path);
    if (content == null || content.isEmpty) return null;
    final decoded = jsonDecode(content);
    if (decoded is! Map) return null;
    return Map<String, Object?>.from(decoded);
  } on Object catch (error) {
    // Transport failures are not "this session has no live config".
    if (environment.isTransportFailure(error)) rethrow;
    return null;
  }
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  return {
    for (final entry in raw.entries)
      entry.key.toString(): entry.value?.toString() ?? '',
  };
}

Map<String, Object?>? _mapFrom(Object? raw) {
  if (raw is Map) return Map<String, Object?>.from(raw);
  return null;
}

class _NamedFile {
  const _NamedFile(this.id, this.path);

  final String id;
  final String path;
}
