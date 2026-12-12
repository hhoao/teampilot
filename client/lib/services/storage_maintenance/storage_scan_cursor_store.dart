import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../io/filesystem.dart';
import 'storage_scan_cursor.dart';

/// Persistence seam for per-session measured sizes.
abstract interface class StorageScanCursorStore {
  Future<Map<String, StorageScanCursor>> readAll();

  /// Merges [cursors] into the file with a single atomic write.
  Future<void> saveBatch(Map<String, StorageScanCursor> cursors);

  /// Removes cursors whose key is no longer on disk. Returns the count removed.
  Future<int> prune(Set<String> activeKeys);
}

/// Whole-map JSON cursor file (`{"version":2,"sessions":{...}}`), one
/// `atomicWrite` per [saveBatch].
class JsonStorageScanCursorStore implements StorageScanCursorStore {
  JsonStorageScanCursorStore({required Filesystem fs, required String filePath})
    : _fs = fs,
      _path = filePath;

  static const int schemaVersion = 2;

  final Filesystem _fs;
  final String _path;
  final LockPool _locks = LockPool();

  Map<String, StorageScanCursor>? _cache;

  Future<Map<String, StorageScanCursor>> _load() async {
    final cached = _cache;
    if (cached != null) return cached;

    final raw = await _fs.readString(_path);
    final map = <String, StorageScanCursor>{};
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        // Only a cursor file written under the current path-rule schema is
        // trustworthy: older versions hold byte splits from the retired
        // name-based rules. Any other version is treated as empty and the
        // next complete scan rewrites it.
        final sessions = decoded is Map && decoded['version'] == schemaVersion
            ? decoded['sessions']
            : null;
        if (sessions is Map) {
          for (final entry in sessions.entries) {
            final value = entry.value;
            if (value is! Map) continue;
            map['${entry.key}'] = StorageScanCursor.fromJson(
              Map<String, Object?>.from(value),
            );
          }
        }
      } on Object {
        // Corrupt cursor file: start clean. Measurements are idempotent.
      }
    }
    _cache = map;
    return map;
  }

  @override
  Future<Map<String, StorageScanCursor>> readAll() async =>
      Map<String, StorageScanCursor>.of(await _load());

  @override
  Future<void> saveBatch(Map<String, StorageScanCursor> cursors) {
    if (cursors.isEmpty) return Future<void>.value();
    return _locks.synchronized(_path, () async {
      final current = await _load();
      final next = Map<String, StorageScanCursor>.of(current)..addAll(cursors);
      await _write(next);
      _cache = next;
    });
  }

  @override
  Future<int> prune(Set<String> activeKeys) {
    return _locks.synchronized(_path, () async {
      final current = await _load();
      final removed = current.keys
          .where((key) => !activeKeys.contains(key))
          .toList(growable: false);
      if (removed.isEmpty) return 0;
      final next = Map<String, StorageScanCursor>.of(current)
        ..removeWhere((key, _) => !activeKeys.contains(key));
      await _write(next);
      _cache = next;
      return removed.length;
    });
  }

  Future<void> _write(Map<String, StorageScanCursor> sessions) {
    final payload = {
      'version': schemaVersion,
      'sessions': {
        for (final entry in sessions.entries) entry.key: entry.value.toJson(),
      },
    };
    return _fs.atomicWrite(
      _path,
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }
}
