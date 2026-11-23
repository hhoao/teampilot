import 'dart:async';
import 'dart:convert';
import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../storage/app_paths.dart';
import '../storage/home_storage.dart';
import '../storage/remote_file_store.dart';

class SkillManifestException implements Exception {
  SkillManifestException(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => 'SkillManifestException: $message';
}

class _SkillPaths {
  const _SkillPaths({
    required this.skillsDir,
    required this.backupsDir,
    required this.manifestPath,
    this.remote,
  });

  final String skillsDir;
  final String backupsDir;
  final String manifestPath;
  final RemoteFileStore? remote;

  bool get isRemote => remote != null;
}

class SkillManifestService {
  SkillManifestService({required HomeStorage storage, String? rootDir})
    : _storage = storage,
      _rootDir = rootDir;

  final HomeStorage _storage;
  final String? _rootDir;

  Future<_SkillPaths> _paths() async {
    if (_rootDir == null) {
      final snap = _storage.context;
      if (snap.storageIsRemote && snap.remoteFileStore != null) {
        final posix = p.Context(style: p.Style.posix);
        return _SkillPaths(
          skillsDir: snap.skillsRoot,
          backupsDir: snap.skillBackupsDir,
          manifestPath: posix.join(snap.skillsRoot, 'manifest.json'),
          remote: snap.remoteFileStore,
        );
      }
    }
    final root = _rootDir ?? _storage.paths.basePath;
    final skillsDir = AppPaths.skillsDirForTeampilotRoot(root);
    return _SkillPaths(
      skillsDir: skillsDir,
      backupsDir: AppPaths.skillBackupsDirForTeampilotRoot(root),
      manifestPath: _storage.fs.pathContext.join(skillsDir, 'manifest.json'),
    );
  }

  String get skillsDir {
    final root = _rootDir ?? _storage.paths.basePath;
    return AppPaths.skillsDirForTeampilotRoot(root);
  }

  String get backupsDir {
    final root = _rootDir ?? _storage.paths.basePath;
    return AppPaths.skillBackupsDirForTeampilotRoot(root);
  }

  Future<List<Skill>> loadSkills() async {
    final m = await _read();
    final list = (m['skills'] as List<dynamic>?) ?? const [];
    return list
        .map((e) => Skill.fromJson((e as Map).cast<String, Object?>()))
        .toList();
  }

  Future<List<SkillBackup>> loadBackups() async {
    final m = await _read();
    final list = (m['backups'] as List<dynamic>?) ?? const [];
    return list
        .map((e) => SkillBackup.fromJson((e as Map).cast<String, Object?>()))
        .toList();
  }

  Future<void> upsertSkill(Skill s) async {
    final m = await _read();
    final list = ((m['skills'] as List<dynamic>?) ?? <dynamic>[]).toList();
    final idx = list.indexWhere((e) => (e as Map)['id'] == s.id);
    if (idx >= 0) {
      list[idx] = s.toJson();
    } else {
      list.add(s.toJson());
    }
    m['skills'] = list;
    await _write(m);
  }

  Future<void> removeSkill(String id) async {
    final m = await _read();
    final list = ((m['skills'] as List<dynamic>?) ?? <dynamic>[]).toList();
    list.removeWhere((e) => (e as Map)['id'] == id);
    m['skills'] = list;
    await _write(m);
  }

  Future<void> addBackup(SkillBackup b) async {
    final m = await _read();
    final list = ((m['backups'] as List<dynamic>?) ?? <dynamic>[]).toList();
    list.add(b.toJson());
    m['backups'] = list;
    await _write(m);
  }

  Future<void> removeBackup(String backupId) async {
    final m = await _read();
    final list = ((m['backups'] as List<dynamic>?) ?? <dynamic>[]).toList();
    list.removeWhere((e) => (e as Map)['backupId'] == backupId);
    m['backups'] = list;
    await _write(m);
  }

  Future<List<SkillBackup>> pruneBackups({int keep = 20}) async {
    final m = await _read();
    final list =
        ((m['backups'] as List<dynamic>?) ?? <dynamic>[])
            .map(
              (e) => SkillBackup.fromJson((e as Map).cast<String, Object?>()),
            )
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (list.length <= keep) return const [];
    final dropped = list.sublist(keep);
    final kept = list.take(keep).toList();
    m['backups'] = kept.map((b) => b.toJson()).toList();
    await _write(m);
    return dropped;
  }

  Future<Map<String, Object?>> _read() async {
    final paths = await _paths();
    if (paths.isRemote) {
      final text = await paths.remote!.readFile(paths.manifestPath);
      if (text == null || text.isEmpty) {
        return <String, Object?>{'version': 1, 'skills': [], 'backups': []};
      }
      try {
        final parsed = json.decode(text);
        if (parsed is! Map) {
          throw SkillManifestException('manifest root is not an object');
        }
        return parsed.cast<String, Object?>();
      } on FormatException catch (e) {
        throw SkillManifestException('manifest.json is corrupt', e);
      }
    }

    final raw = await _storage.fs.readString(paths.manifestPath);
    if (raw == null || raw.isEmpty) {
      return <String, Object?>{'version': 1, 'skills': [], 'backups': []};
    }
    try {
      final parsed = json.decode(raw);
      if (parsed is! Map) {
        throw SkillManifestException('manifest root is not an object');
      }
      return parsed.cast<String, Object?>();
    } on FormatException catch (e) {
      throw SkillManifestException('manifest.json is corrupt', e);
    }
  }

  Future<void> _write(Map<String, Object?> data) async {
    final paths = await _paths();
    data['version'] = data['version'] ?? 1;
    final text = const JsonEncoder.withIndent('  ').convert(data);
    if (paths.isRemote) {
      final store = paths.remote!;
      await store.ensureDirectory(paths.skillsDir);
      await store.writeFile(paths.manifestPath, text);
      return;
    }
    await _storage.fs.ensureDir(paths.skillsDir);
    await _storage.fs.atomicWrite(paths.manifestPath, text);
  }

  Future<String> resolveSkillsDir() async => (await _paths()).skillsDir;

  /// Returns the installed skill's `SKILL.md`, or null if the file is missing.
  Future<String?> readSkillMarkdown(String directory) async {
    final fs = _storage.fs;
    final ctx = fs.pathContext;
    final path = ctx.join(await resolveSkillsDir(), directory, 'SKILL.md');
    return fs.readString(path);
  }

  Future<String> resolveBackupsDir() async => (await _paths()).backupsDir;

  Future<RemoteFileStore?> remoteFileStore() async => (await _paths()).remote;
}
