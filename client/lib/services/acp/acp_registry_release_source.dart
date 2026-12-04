import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../utils/logging/logger_utils.dart';
import '../storage/home_storage.dart';

/// Official Agent Client Protocol registry.
const acpRegistryUrl =
    'https://cdn.agentclientprotocol.com/registry/v1/latest/registry.json';

/// How long a failed refresh suppresses further network attempts.
const acpRegistryFailureBackoff = Duration(minutes: 5);

/// Registry-backed [AcpAdapterReleaseSource] with a disk cache.
///
/// Never throws: a failed refresh falls back to the cached document, and a
/// missing cache yields `null` so callers use their pinned defaults.
///
/// Stale data is served immediately and refreshed in the background
/// (stale-while-revalidate); only a cold cache with nothing to serve makes a
/// lookup wait for the network.
///
/// A failed refresh starts a [failureBackoff] window during which lookups
/// answer from memory or the cache only, so an offline config page does not
/// pay the request timeout again on every adapter row.
final class AcpRegistryReleaseSource implements AcpAdapterReleaseSource {
  AcpRegistryReleaseSource({
    required HomeStorage storage,
    http.Client? httpClient,
    this.ttl = const Duration(hours: 1),
    this.failureBackoff = acpRegistryFailureBackoff,
    DateTime Function()? clock,
  }) : _storage = storage,
       _injectedHttp = httpClient,
       _clock = clock ?? DateTime.now;

  static const _requestTimeout = Duration(seconds: 30);

  final HomeStorage _storage;

  /// Client supplied by tests; production creates one per fetch so nothing has
  /// to dispose this source.
  final http.Client? _injectedHttp;
  final Duration ttl;
  final Duration failureBackoff;
  final DateTime Function() _clock;

  Map<String, AcpAdapterRelease>? _agents;
  DateTime? _fetchedAt;
  DateTime? _retryAfter;
  Future<void>? _inFlight;

  /// The background refresh currently in flight, including its cache write.
  ///
  /// Tests that assert the durable cache wait on this rather than polling the
  /// file: on Windows a reader that reopens the destination during the atomic
  /// replace makes the rename fail with a sharing violation.
  @visibleForTesting
  Future<void>? get pendingRefresh => _inFlight;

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
    if (_inBackoff()) return;
    if (_agents == null) {
      // Nothing in memory yet: one cache read, then decide whether the caller
      // has to wait for the network.
      final disk = await _readCache();
      if (disk != null) {
        _agents = disk.agents;
        _fetchedAt = disk.fetchedAt;
        if (!_isStale()) return;
      }
    }
    if (_agents == null) {
      // Nothing cached at all: the caller needs this answer, so refresh inline.
      await _refresh();
      return;
    }
    // Stale data is good enough for a version badge: answer now and refresh
    // behind the caller's back.
    _startRefresh();
  }

  Future<void> _refresh() {
    final pending = _inFlight;
    if (pending != null) return pending;
    final task = _load();
    _inFlight = task;
    // `_load` never throws, but clear the slot however it settles.
    unawaited(
      task.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_inFlight, task)) _inFlight = null;
      }),
    );
    return task;
  }

  void _startRefresh() {
    if (_inFlight != null) return;
    unawaited(_refresh());
  }

  Future<void> _load() async {
    try {
      final response = await _fetch();
      if (response.statusCode != 200) {
        _scheduleRetry();
        AppLogger.instance.w(
          '[acp-registry] registry fetch returned ${response.statusCode}',
        );
        return;
      }
      final agents = _parse(response.body);
      if (agents == null) {
        _scheduleRetry();
        AppLogger.instance.w('[acp-registry] registry payload was not usable');
        return;
      }
      _agents = agents;
      _fetchedAt = _clock();
      _retryAfter = null;
      await _writeCache(response.body);
    } on Object catch (error) {
      _scheduleRetry();
      AppLogger.instance.w('[acp-registry] registry fetch failed: $error');
    }
  }

  /// One request per refresh: production builds and closes a client inline, so
  /// the source owns no long-lived socket to dispose.
  Future<http.Response> _fetch() async {
    final uri = Uri.parse(acpRegistryUrl);
    final injected = _injectedHttp;
    if (injected != null) return injected.get(uri).timeout(_requestTimeout);
    final client = http.Client();
    try {
      return await client.get(uri).timeout(_requestTimeout);
    } finally {
      client.close();
    }
  }

  bool _inBackoff() {
    final until = _retryAfter;
    return until != null && _clock().isBefore(until);
  }

  void _scheduleRetry() => _retryAfter = _clock().add(failureBackoff);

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
    try {
      final raw = await _storage.fs.readString(_cachePath);
      if (raw == null || raw.trim().isEmpty) return null;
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
    return AcpNpmDistribution(package: package, args: _stringList(raw['args']));
  }

  List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is String) value,
    ];
  }
}
