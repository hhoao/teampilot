import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../models/registry_skill_entry.dart';
import '../../../models/skill_registry_source.dart';
import '../marketplace/skill_marketplace_source.dart';
import '../package/skill_package_archive.dart';
import '../package/skill_package_resolver.dart';
import 'skill_registry_source.dart';

class SkillHubRegistrySource
    implements SkillRegistrySource, SkillPackageResolver {
  SkillHubRegistrySource(this.config, {http.Client? client})
    : _client = client ?? http.Client();

  final SkillRegistrySourceConfig config;
  final http.Client _client;

  String get _baseUrl {
    final url = config.baseUrlOrDefault;
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  @override
  String get id => config.id;

  @override
  String get label => config.label;

  @override
  bool get enabled => config.enabled;

  @override
  SkillRegistryKind get kind => SkillRegistryKind.api;

  @override
  MarketplaceCapabilities get capabilities => const MarketplaceCapabilities();

  @override
  Future<SkillRegistryPage> search(SkillRegistryQuery query) async {
    final uri = Uri.parse('$_baseUrl/api/v1/skills').replace(
      queryParameters: {
        if (query.query.trim().isNotEmpty) 'query': query.query.trim(),
        'page': '${query.page}',
        'limit': '${query.limit}',
      },
    );
    final body = await _getJson(uri);
    final rawItems = body['items'];
    final entries = <RegistrySkillEntry>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final m = raw.cast<String, Object?>();
        final slug = (m['slug'] as String?)?.trim() ?? '';
        if (slug.isEmpty) continue;
        final stats = (m['stats'] as Map?)?.cast<String, Object?>() ?? const {};
        final latest =
            (m['latestVersion'] as Map?)?.cast<String, Object?>() ?? const {};
        final display = (m['displayName'] as String?)?.trim();
        entries.add(
          RegistrySkillEntry(
            key: '${config.id}:$slug',
            name: display == null || display.isEmpty ? slug : display,
            description: (m['summary'] as String?) ?? '',
            sourceLabel: config.label,
            detailUrl: '$_baseUrl/skills/$slug',
            metrics: CatalogMetrics(
              adoptionCount: (stats['installs'] as num?)?.toInt(),
              rating: (stats['rating'] as num?)?.toDouble(),
              ratingCount: (stats['ratingCount'] as num?)?.toInt(),
              updatedAtMs: _epochMilliseconds(m['updatedAt']),
            ),
            install: PackageSpec(
              registryId: config.id,
              slug: slug,
              version: (latest['version'] as String?)?.trim(),
            ),
          ),
        );
      }
    }
    return SkillRegistryPage(
      entries: entries,
      hasNext: body['nextCursor'] != null,
    );
  }

  @override
  Future<SkillPackageInstallPlan> resolvePackage(String slug) async {
    final trimmed = slug.trim();
    if (trimmed.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        'empty slug',
      );
    }
    final uri = Uri.parse(
      '$_baseUrl/api/v1/skills/${Uri.encodeComponent(trimmed)}/install',
    );
    final Map<String, Object?> body;
    try {
      body = await _getJson(uri);
    } on MarketplaceAuthException catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        e.message,
      );
    } on MarketplaceFetchException catch (e) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        e.message,
      );
    }
    final archive = (body['archive'] as Map?)?.cast<String, Object?>();
    final version = (archive?['version'] as String?)?.trim();
    final downloadUrl = (archive?['downloadUrl'] as String?)?.trim();
    if (body['ok'] != true ||
        version == null ||
        version.isEmpty ||
        downloadUrl == null ||
        downloadUrl.isEmpty) {
      throw SkillPackageException(
        SkillPackageErrorCode.resolveFailed,
        'malformed install plan',
      );
    }
    return SkillPackageInstallPlan(version: version, downloadUrl: downloadUrl);
  }

  @override
  Future<void> testConnection() async {
    await search(const SkillRegistryQuery(page: 1, limit: 1));
  }

  @override
  Future<void> setApiKey(String key) async {}

  Future<Map<String, Object?>> _getJson(Uri uri) async {
    final http.Response resp;
    try {
      resp = await _client
          .get(
            uri,
            headers: {
              if (config.hasApiToken)
                'Authorization': 'Bearer ${config.apiToken!.trim()}',
            },
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      throw MarketplaceFetchException('SkillHub network error: $e', e);
    }
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw MarketplaceAuthException('SkillHub HTTP ${resp.statusCode}');
    }
    if (resp.statusCode != 200) {
      throw MarketplaceFetchException('SkillHub HTTP ${resp.statusCode}');
    }
    try {
      final decoded = json.decode(resp.body);
      if (decoded is! Map) throw const FormatException('expected object');
      return decoded.cast<String, Object?>();
    } catch (e) {
      throw MarketplaceFetchException('SkillHub parse error: $e', e);
    }
  }

  static int? _epochMilliseconds(Object? value) {
    if (value == null) return null;
    final numeric = value is num ? value.toInt() : int.tryParse('$value');
    if (numeric != null) {
      return numeric.abs() < 100000000000 ? numeric * 1000 : numeric;
    }
    return DateTime.tryParse('$value')?.millisecondsSinceEpoch;
  }
}
