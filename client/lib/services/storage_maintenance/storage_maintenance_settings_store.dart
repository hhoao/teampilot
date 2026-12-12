import 'dart:convert';

import '../io/filesystem.dart';
import '../storage/home_storage.dart';

class StorageMaintenanceSettings {
  const StorageMaintenanceSettings({
    this.autoEnabled = false,
    this.lastRunAt = 0,
    this.cutoffDays = 30,
  });

  factory StorageMaintenanceSettings.fromJson(Map<String, Object?> json) {
    final cutoff = json['cutoffDays'];
    return StorageMaintenanceSettings(
      autoEnabled: json['autoEnabled'] == true,
      lastRunAt: json['lastRunAt'] is int ? json['lastRunAt']! as int : 0,
      cutoffDays: cutoff is int && cutoff >= 1 && cutoff <= 3650 ? cutoff : 30,
    );
  }

  final bool autoEnabled;
  final int lastRunAt;
  final int cutoffDays;

  StorageMaintenanceSettings copyWith({
    bool? autoEnabled,
    int? lastRunAt,
    int? cutoffDays,
  }) {
    return StorageMaintenanceSettings(
      autoEnabled: autoEnabled ?? this.autoEnabled,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      cutoffDays: cutoffDays ?? this.cutoffDays,
    );
  }

  Map<String, Object?> toJson() => {
    'autoEnabled': autoEnabled,
    'lastRunAt': lastRunAt,
    'cutoffDays': cutoffDays,
  };
}

/// Persists the storage settings on the home plane
/// (`<teampilotRoot>/ui/storage-maintenance.json`).
class StorageMaintenanceSettingsStore {
  StorageMaintenanceSettingsStore({
    required HomeStorage storage,
    Filesystem? fs,
    String? pathOverride,
  }) : _storage = storage,
       _fsOverride = fs,
       _pathOverride = pathOverride;

  final HomeStorage _storage;
  final Filesystem? _fsOverride;
  final String? _pathOverride;

  Filesystem get _fs => _fsOverride ?? _storage.fs;
  String get _path => _pathOverride ?? _storage.paths.storageMaintenanceJson;

  Future<StorageMaintenanceSettings> load() async {
    try {
      final raw = await _fs.readString(_path);
      if (raw == null || raw.trim().isEmpty) {
        return const StorageMaintenanceSettings();
      }
      return StorageMaintenanceSettings.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on Object {
      return const StorageMaintenanceSettings();
    }
  }

  Future<void> save(StorageMaintenanceSettings settings) async {
    await _fs.ensureDir(_fs.pathContext.dirname(_path));
    await _fs.atomicWrite(
      _path,
      const JsonEncoder.withIndent('  ').convert(settings.toJson()),
    );
  }
}
