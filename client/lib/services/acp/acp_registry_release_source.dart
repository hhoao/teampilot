import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../utils/logging/logger_utils.dart';
import '../storage/home_storage.dart';

/// Official Agent Client Protocol registry.
const acpRegistryUrl =
    'https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json';

/// Registry-backed [AcpAdapterReleaseSource] with a disk cache.
///
/// Never throws: a failed refresh falls back to the cached document, and a
/// missing cache yields `null` so callers use their pinned defaults.
final class AcpRegistryReleaseSource implements AcpAdapterReleaseSource {
  AcpRegistryReleaseSource({
    required HomeStorage storage,
    http.Client? httpClient,
    this.ttl = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : _storage = storage,
       _http = httpClient ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final HomeStorage _storage;
  final http.Client _http;
  final Duration ttl;
  final DateTime Function() _clock;

  Map<String, AcpAdapterRelease>? _agents;
  DateTime? _fetchedAt;
  Future<void>? _inFlight;

  @override
  Future<AcpAdapterRelease?> releaseFor(String registryId) async {
    final id = registryId.trim();
    if (id.isEmpty) return null;
    try {
      await _ensureLoaded();
    } on Object catch (error) {
      AppLogger.instance.w('[acp-registry] registry load failed: $error');
    }
    return _agents?[id];
  }

  Future<void> _ensureLoaded() async {
    if (_agents != null && !_isStale()) return;
    final pending = _inFlight;
    if (pending != null) return pending;
    final task = _load();
    _inFlight = task;
    try {
      await task;
    } finally {
      _inFlight = null;
    }
  }

  Future<void> _load() async {
    final disk = await _readCache();
    if (disk != null) {
      _agents = disk.agents;
      _fetchedAt = disk.fetchedAt;
      if (!_isStale()) return;
    }
    try {
      final response = await _http
          .get(Uri.parse(acpRegistryUrl))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        AppLogger.instance.w(
          '[acp-registry] registry fetch returned ${response.statusCode}',
        );
        return;
      }
      final agents = _parse(response.body);
      if (agents == null) {
        AppLogger.instance.w('[acp-registry] registry payload was not usable');
        return;
      }
      _agents = agents;
      _fetchedAt = _clock();
      await _writeCache(response.body);
    } on Object catch (error) {
      AppLogger.instance.w('[acp-registry] registry fetch failed: $error');
    }
  }

  bool _isStale() {
    final fetchedAt = _fetchedAt;
    if (fetchedAt == null) return true;
    return _clock().difference(fetchedAt) > ttl;
  }

  String get _cachePath => _storage.fs.pathContext.join(
    _storage.context.acpRegistryCacheDir,
    'registry.json',
  );

  Future<({Map<String, AcpAdapterRelease> agents, DateTime fetchedAt})?>
  _readCache() async {
    final raw = await _storage.fs.readString(_cachePath);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final fetchedAt = DateTime.tryParse('${decoded['fetchedAt']}');
      final payload = decoded['payload'];
      if (fetchedAt == null || payload is! Map) return null;
      final agents = _parse(jsonEncode(payload));
      if (agents == null) return null;
      return (agents: agents, fetchedAt: fetchedAt.toUtc());
    } on Object {
      return null;
    }
  }

  Future<void> _writeCache(String payload) async {
    try {
      await _storage.fs.ensureDir(_storage.context.acpRegistryCacheDir);
      await _storage.fs.atomicWrite(
        _cachePath,
        jsonEncode({
          'fetchedAt': _clock().toUtc().toIso8601String(),
          'payload': jsonDecode(payload),
        }),
      );
    } on Object catch (error) {
      AppLogger.instance.w('[acp-registry] cache write failed: $error');
    }
  }

  Map<String, AcpAdapterRelease>? _parse(String body) {
    try {
      final root = jsonDecode(body);
      if (root is! Map) return null;
      final schema = root['version'];
      if (schema is! String || !schema.startsWith('1.')) return null;
      final agents = root['agents'];
      if (agents is! List) return null;

      final parsed = <String, AcpAdapterRelease>{};
      for (final entry in agents) {
        if (entry is! Map) continue;
        final id = entry['id'];
        final version = entry['version'];
        final distribution = entry['distribution'];
        if (id is! String || version is! String || distribution is! Map) {
          continue;
        }
        final binary = _parseBinary(distribution['binary']);
        final npm = _parseNpm(distribution['npx']);
        if (binary.isEmpty && npm == null) continue;
        parsed[id] = AcpAdapterRelease(
          id: id,
          version: version,
          binaryTargets: binary,
          npm: npm,
        );
      }
      return parsed;
    } on Object {
      return null;
    }
  }

  Map<String, AcpBinaryTarget> _parseBinary(Object? raw) {
    if (raw is! Map) return const {};
    final targets = <String, AcpBinaryTarget>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! Map) continue;
      final archive = value['archive'];
      final cmd = value['cmd'];
      if (archive is! String || cmd is! String) continue;
      final sha = value['sha256'];
      targets[key] = AcpBinaryTarget(
        archive: archive,
        cmd: cmd,
        args: _stringList(value['args']),
        sha256: sha is String && sha.isNotEmpty ? sha : null,
      );
    }
    return targets;
  }

  AcpNpmDistribution? _parseNpm(Object? raw) {
    if (raw is! Map) return null;
    final package = raw['package'];
    if (package is! String || package.isEmpty) return null;
    return AcpNpmDistribution(
      package: package,
      args: _stringList(raw['args']),
    );
  }

  List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is String) value,
    ];
  }
}
