import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../utils/logging/logger.dart';
import '../storage/home_storage.dart';
import 'skill_fetch_service.dart';
import 'skill_manifest_service.dart';
import 'skill_repo_disk_cache_service.dart';
import './package/skill_package_archive.dart';
import './package/skill_package_resolver.dart';

/// Why an install/update failed, so the UI can localize user-facing copy.
enum SkillInstallErrorCode { generic, alreadyExists, sourceUnavailable }

class SkillInstallException implements Exception {
  SkillInstallException(
    this.message, {
    this.cause,
    this.code = SkillInstallErrorCode.generic,
  });
  final String message;
  final Object? cause;
  final SkillInstallErrorCode code;
  @override
  String toString() => 'SkillInstallException: $message';
}

class SkillInstallService {
  SkillInstallService({
    required HomeStorage storage,
    required this.manifest,
    SkillFetchService? fetch,
    SkillRepoDiskCacheService? repoCache,
    SkillPackageArchive? packageArchive,
    SkillPackageResolverLookup? packageResolvers,
  }) : _storage = storage,
       fetch = fetch ?? SkillFetchService(),
       repoCache =
           repoCache ??
           SkillRepoDiskCacheService(storage: storage, fetch: fetch),
       _packageArchive = packageArchive ?? SkillPackageArchive(),
       _packageResolvers = packageResolvers;

  final HomeStorage _storage;
  final SkillManifestService manifest;
  final SkillFetchService fetch;
  final SkillRepoDiskCacheService repoCache;
  final SkillPackageArchive _packageArchive;
  final SkillPackageResolverLookup? _packageResolvers;
  static const int backupRetention = 20;

  Future<SkillPackageResolver?> _resolverFor(SkillOrigin origin) async {
    final registryId = origin.registryId?.trim() ?? '';
    final lookup = _packageResolvers;
    if (registryId.isEmpty || lookup == null) return null;
    try {
      return await lookup(registryId);
    } catch (e) {
      appLogger.w('[skills] resolver lookup failed for $registryId: $e');
      return null;
    }
  }

  static Version? _tryVersion(String text) {
    try {
      return Version.parse(text.trim());
    } on FormatException {
      return null;
    }
  }

  static bool _isNewerVersion(String remote, String? current) {
    final remoteVersion = _tryVersion(remote);
    if (remoteVersion == null) return remote.trim() != (current ?? '');
    final currentVersion = current == null ? null : _tryVersion(current);
    if (currentVersion == null) return true;
    return remoteVersion > currentVersion;
  }

  String _idFor({
    String? repoOwner,
    String? repoName,
    required String basename,
  }) {
    if (repoOwner != null && repoName != null) {
      return '$repoOwner/$repoName:$basename';
    }
    return 'local:$basename';
  }

  Future<void> _installFiles({
    required String basename,
    required Map<String, Uint8List> files,
    required bool overwrite,
  }) async {
    final remote = await manifest.remoteFileStore();
    final skillsDir = await manifest.resolveSkillsDir();
    if (remote != null) {
      final posix = p.Context(style: p.Style.posix);
      final base = posix.join(skillsDir, basename);
      if (!overwrite && await remote.fileExists(posix.join(base, 'SKILL.md'))) {
        throw SkillInstallException(
          'A skill already exists at $base',
          code: SkillInstallErrorCode.alreadyExists,
        );
      }
      await remote.removeRecursive(base);
      await remote.ensureDirectory(base);
      for (final entry in files.entries) {
        final target = posix.join(base, entry.key);
        final parent = posix.dirname(target);
        if (parent.isNotEmpty && parent != '.' && parent != '/') {
          await remote.ensureDirectory(parent);
        }
        await remote.writeBytes(target, entry.value);
      }
      return;
    }

    final fs = _storage.fs;
    final ctx = fs.pathContext;
    final base = ctx.join(skillsDir, basename);
    if ((await fs.stat(base)).exists) {
      if (!overwrite) {
        throw SkillInstallException(
          'A skill already exists at $base',
          code: SkillInstallErrorCode.alreadyExists,
        );
      }
      await fs.removeRecursive(base);
    }
    await fs.ensureDir(base);
    for (final entry in files.entries) {
      final target = ctx.join(base, entry.key);
      await fs.ensureDir(ctx.dirname(target));
      await fs.writeBytes(target, entry.value);
    }
  }

  String _hashSkillMd(Map<String, Uint8List> files) {
    final bytes = files['SKILL.md'];
    if (bytes == null) {
      throw SkillInstallException('payload missing SKILL.md');
    }
    return sha256.convert(bytes).toString();
  }

  Future<Skill> installLocal({
    required String basename,
    required Map<String, Uint8List> files,
    required String? repoOwner,
    required String? repoName,
    required String? repoBranch,
    required String? readmeUrl,
    required String name,
    required String description,
    bool overwrite = false,
    String? idOverride,
    SkillOrigin? origin,
    bool enabled = true,
    int? installedAt,
  }) async {
    await _installFiles(basename: basename, files: files, overwrite: overwrite);

    final hash = _hashSkillMd(files);
    final now = DateTime.now().millisecondsSinceEpoch;
    final override = idOverride?.trim();
    final id = (override != null && override.isNotEmpty)
        ? override
        : _idFor(repoOwner: repoOwner, repoName: repoName, basename: basename);
    final skill = Skill(
      id: id,
      name: name,
      description: description,
      directory: basename,
      repoOwner: repoOwner,
      repoName: repoName,
      repoBranch: repoBranch,
      readmeUrl: readmeUrl,
      origin: origin,
      enabled: enabled,
      installedAt: installedAt ?? now,
      contentHash: hash,
      updatedAt: now,
    );
    await manifest.upsertSkill(skill);
    return skill;
  }

  static String? _nonEmpty(String? value) {
    final t = value?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  static String _safeSkillId(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9._:-]'), '-');

  String _packageSkillId(PackageInstruction step) {
    final explicit = _nonEmpty(step.id);
    final String id;
    if (explicit != null) {
      id = _safeSkillId(explicit);
    } else {
      final registryId = _nonEmpty(step.registryId);
      final slug = _nonEmpty(step.slug);
      if (registryId == null || slug == null) {
        throw SkillPackageException(
          SkillPackageErrorCode.resolveFailed,
          'package id missing',
        );
      }
      id = _safeSkillId('$registryId:$slug');
    }
    // The id becomes the install directory; reject anything that could escape
    // the skills root (empty, `.`, `..`, or a path separator).
    final directory = id.replaceAll(':', '-');
    if (id.isEmpty ||
        directory.isEmpty ||
        directory == '.' ||
        directory == '..' ||
        id.contains('/') ||
        id.contains(r'\')) {
      throw SkillPackageException(
        SkillPackageErrorCode.invalidArchive,
        'unsafe package id: $id',
      );
    }
    return id;
  }

  Future<Skill> installPackage(
    PackageInstruction step, {
    bool overwrite = false,
    bool enabled = true,
    int? installedAt,
  }) async {
    final id = _packageSkillId(step);
    final directory = id.replaceAll(':', '-');
    final registryId = _nonEmpty(step.registryId);
    final slug = _nonEmpty(step.slug);
    final files = await _packageArchive.fetch(
      url: step.url,
      sha256: _nonEmpty(step.sha256),
      expectedSlug: slug,
      expectedVersion: _nonEmpty(step.version),
    );
    final skillMd = files['SKILL.md'];
    if (skillMd == null) {
      throw SkillPackageException(SkillPackageErrorCode.missingSkillMd);
    }
    final fm = parseSkillFrontmatter(
      utf8.decode(skillMd, allowMalformed: true),
    );

    // Atomic replace: snapshot an existing skill before overwriting so a
    // mid-write failure restores the original directory instead of leaving a
    // partial one (mirrors updateSkill's uninstall/restoreBackup pattern).
    SkillBackup? backup;
    if (overwrite) {
      Skill? existing;
      for (final s in await manifest.loadSkills()) {
        if (s.directory == directory) {
          existing = s;
          break;
        }
      }
      if (existing != null) {
        backup = await uninstall(existing);
      }
    }
    try {
      return await installLocal(
        basename: directory,
        files: files,
        repoOwner: null,
        repoName: null,
        repoBranch: null,
        readmeUrl: null,
        name: fm.name,
        description: fm.description,
        overwrite: overwrite,
        idOverride: id,
        origin: registryId == null || slug == null
            ? null
            : SkillOrigin.package(
                registryId: registryId,
                slug: slug,
                version: _nonEmpty(step.version),
              ),
        enabled: enabled,
        installedAt: installedAt,
      );
    } catch (e) {
      if (backup != null) {
        try {
          await _discardSkillDir(directory);
          await restoreBackup(backup);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Removes a (possibly partial) skill directory before restoring a backup.
  Future<void> _discardSkillDir(String directory) async {
    final remote = await manifest.remoteFileStore();
    final skillsDir = await manifest.resolveSkillsDir();
    if (remote != null) {
      final posix = p.Context(style: p.Style.posix);
      await remote.removeRecursive(posix.join(skillsDir, directory));
      return;
    }
    final fs = _storage.fs;
    await fs.removeRecursive(fs.pathContext.join(skillsDir, directory));
  }

  Future<Skill> installFromDiscovery(
    DiscoverableSkill d, {
    bool overwrite = false,
    String? idOverride,
  }) async {
    final repo = SkillRepo(
      owner: d.repoOwner,
      name: d.repoName,
      branch: d.repoBranch,
    );
    final files = await _loadSkillFiles(repo, d.directory);
    final basename = p.basename(d.directory);
    return installLocal(
      basename: basename,
      files: files,
      repoOwner: d.repoOwner,
      repoName: d.repoName,
      repoBranch: d.repoBranch,
      readmeUrl: d.readmeUrl,
      name: d.name,
      description: d.description,
      overwrite: overwrite,
      idOverride: idOverride ?? d.id,
    );
  }

  /// Each top-level subdirectory containing SKILL.md is installed as a
  /// separate `local` skill.
  Future<List<Skill>> installFromZip(
    File zipFile, {
    bool overwrite = false,
  }) async {
    final bytes = await zipFile.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final byDir = <String, Map<String, Uint8List>>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final parts = file.name.split('/');
      if (parts.length < 2) continue;
      if (parts.any((s) => s == '__MACOSX')) continue;
      final dir = parts.first;
      final rel = parts.sublist(1).join('/');
      (byDir[dir] ??= {})[rel] = Uint8List.fromList(file.content as List<int>);
    }
    final installed = <Skill>[];
    for (final entry in byDir.entries) {
      final files = entry.value;
      if (!files.containsKey('SKILL.md')) continue;
      try {
        final fm = parseSkillFrontmatter(
          String.fromCharCodes(files['SKILL.md']!),
        );
        installed.add(
          await installLocal(
            basename: entry.key,
            files: files,
            repoOwner: null,
            repoName: null,
            repoBranch: null,
            readmeUrl: null,
            name: fm.name,
            description: fm.description,
            overwrite: overwrite,
          ),
        );
      } on SkillParseException catch (e) {
        appLogger.w('[skills] zip entry ${entry.key} skipped: ${e.message}');
      }
    }
    return installed;
  }

  Future<SkillBackup> uninstall(Skill skill) async {
    final remote = await manifest.remoteFileStore();
    final skillsDir = await manifest.resolveSkillsDir();
    final backupsDirPath = await manifest.resolveBackupsDir();
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final backupId = '${skill.directory}-$ts';
    late final String targetPath;

    if (remote != null) {
      final posix = p.Context(style: p.Style.posix);
      targetPath = posix.join(backupsDirPath, backupId);
      final src = posix.join(skillsDir, skill.directory);
      if (!await remote.fileExists(posix.join(src, 'SKILL.md'))) {
        await manifest.removeSkill(skill.id);
        throw SkillInstallException('Skill directory $src missing on disk');
      }
      await remote.ensureDirectory(backupsDirPath);
      await remote.removeRecursive(targetPath);
      await remote.movePath(src, targetPath);
    } else {
      final fs = _storage.fs;
      final ctx = fs.pathContext;
      targetPath = ctx.join(backupsDirPath, backupId);
      final src = ctx.join(skillsDir, skill.directory);
      if (!(await fs.stat(ctx.join(src, 'SKILL.md'))).isFile) {
        await manifest.removeSkill(skill.id);
        throw SkillInstallException('Skill directory $src missing on disk');
      }
      await fs.ensureDir(backupsDirPath);
      await fs.removeRecursive(targetPath);
      await _movePath(src, targetPath);
    }
    final backup = SkillBackup(
      backupId: backupId,
      backupPath: targetPath,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      skill: skill,
    );
    await manifest.removeSkill(skill.id);
    await manifest.addBackup(backup);
    final dropped = await manifest.pruneBackups(keep: backupRetention);
    for (final d in dropped) {
      try {
        if (remote != null) {
          await remote.removeRecursive(d.backupPath);
        } else {
          await _storage.fs.removeRecursive(d.backupPath);
        }
      } catch (e) {
        appLogger.w(
          '[skills] failed to delete pruned backup ${d.backupPath}: $e',
        );
      }
    }
    return backup;
  }

  Future<Skill> restoreBackup(SkillBackup backup) async {
    final remote = await manifest.remoteFileStore();
    final skillsDir = await manifest.resolveSkillsDir();

    if (remote != null) {
      final posix = p.Context(style: p.Style.posix);
      final targetPath = posix.join(skillsDir, backup.skill.directory);
      if (!await remote.fileExists(posix.join(backup.backupPath, 'SKILL.md'))) {
        throw SkillInstallException(
          'Backup payload missing at ${backup.backupPath}',
        );
      }
      if (await remote.fileExists(posix.join(targetPath, 'SKILL.md'))) {
        throw SkillInstallException('Target $targetPath already exists');
      }
      await remote.movePath(backup.backupPath, targetPath);
    } else {
      final fs = _storage.fs;
      final ctx = fs.pathContext;
      final targetPath = ctx.join(skillsDir, backup.skill.directory);
      if (!(await fs.stat(ctx.join(backup.backupPath, 'SKILL.md'))).isFile) {
        throw SkillInstallException(
          'Backup payload missing at ${backup.backupPath}',
        );
      }
      if ((await fs.stat(ctx.join(targetPath, 'SKILL.md'))).isFile) {
        throw SkillInstallException('Target $targetPath already exists');
      }
      await _movePath(backup.backupPath, targetPath);
    }
    final restored = backup.skill.copyWith(
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await manifest.upsertSkill(restored);
    await manifest.removeBackup(backup.backupId);
    return restored;
  }

  Future<void> deleteBackup(SkillBackup backup) async {
    final remote = await manifest.remoteFileStore();
    if (remote != null) {
      await remote.removeRecursive(backup.backupPath);
    } else {
      await _storage.fs.removeRecursive(backup.backupPath);
    }
    await manifest.removeBackup(backup.backupId);
  }

  Future<List<UnmanagedSkill>> scanUnmanaged() async {
    final fs = _storage.fs;
    final ctx = fs.pathContext;
    final skillsDir = manifest.skillsDir;
    if (!(await fs.stat(skillsDir)).isDirectory) return const [];

    final installed = (await manifest.loadSkills())
        .map((s) => s.directory)
        .toSet();
    final out = <UnmanagedSkill>[];
    for (final entry in await fs.listDir(skillsDir)) {
      if (!entry.isDirectory) continue;
      if (installed.contains(entry.name)) continue;
      final dirPath = ctx.join(skillsDir, entry.name);
      final skillMdPath = ctx.join(dirPath, 'SKILL.md');
      if (!(await fs.stat(skillMdPath)).isFile) continue;
      try {
        final text = await fs.readString(skillMdPath);
        if (text == null) continue;
        final fm = parseSkillFrontmatter(text);
        out.add(
          UnmanagedSkill(
            directory: entry.name,
            name: fm.name,
            description: fm.description,
            path: dirPath,
          ),
        );
      } on SkillParseException {
        continue;
      }
    }
    return out;
  }

  Future<List<Skill>> importUnmanaged(List<UnmanagedSkill> skills) async {
    final added = <Skill>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final fs = _storage.fs;
    final ctx = fs.pathContext;
    for (final u in skills) {
      final skillMdPath = ctx.join(u.path, 'SKILL.md');
      final bytes = await fs.readBytes(skillMdPath);
      if (bytes == null) continue;
      final hash = sha256.convert(bytes).toString();
      final skill = Skill(
        id: 'local:${u.directory}',
        name: u.name,
        description: u.description ?? '',
        directory: u.directory,
        enabled: true,
        installedAt: now,
        updatedAt: now,
        contentHash: hash,
      );
      await manifest.upsertSkill(skill);
      added.add(skill);
    }
    return added;
  }

  /// Upserts a [Skill] for an on-disk dir under [skillsDir] using an explicit [id].
  ///
  /// Used after `script` acquire so the primary row matches `expectedLocalId`.
  Future<Skill> registerInstalledDirectory({
    required String id,
    required String directory,
    SkillOrigin? origin,
    String? readmeUrl,
  }) async {
    final fs = _storage.fs;
    final ctx = fs.pathContext;
    final skillsDir = await manifest.resolveSkillsDir();
    final dirPath = ctx.join(skillsDir, directory);
    final skillMdPath = ctx.join(dirPath, 'SKILL.md');
    final bytes = await fs.readBytes(skillMdPath);
    if (bytes == null) {
      throw SkillInstallException('Missing SKILL.md under $directory');
    }
    final text = await fs.readString(skillMdPath);
    if (text == null) {
      throw SkillInstallException('Could not read SKILL.md under $directory');
    }
    final fm = parseSkillFrontmatter(text);
    final now = DateTime.now().millisecondsSinceEpoch;
    final skill = Skill(
      id: id,
      name: fm.name,
      description: fm.description,
      directory: directory,
      readmeUrl: readmeUrl,
      origin: origin,
      enabled: true,
      installedAt: now,
      updatedAt: now,
      contentHash: sha256.convert(bytes).toString(),
    );
    await manifest.upsertSkill(skill);
    return skill;
  }

  Future<List<SkillUpdateInfo>> checkUpdates(List<Skill> installed) async {
    final updates = <SkillUpdateInfo>[];
    for (final s in installed) {
      final origin = s.effectiveOrigin;
      if (origin?.kind == SkillOriginKind.package) {
        try {
          final resolver = await _resolverFor(origin!);
          if (resolver == null) {
            appLogger.d('[skills] package source unavailable for ${s.id}');
            continue;
          }
          final plan = await resolver.resolvePackage(origin.slug ?? '');
          if (!_isNewerVersion(plan.version, origin.version)) continue;
          updates.add(
            SkillUpdateInfo(
              id: s.id,
              name: s.name,
              currentHash: s.contentHash,
              remoteHash: plan.version,
              currentVersion: origin.version,
              remoteVersion: plan.version,
            ),
          );
        } catch (e) {
          appLogger.w('[skills] package update check failed for ${s.id}: $e');
        }
        continue;
      }
      if (s.repoOwner == null || s.repoName == null || s.repoBranch == null) {
        continue;
      }
      try {
        final remote = await fetch.fetchRawSkillMd(
          owner: s.repoOwner!,
          name: s.repoName!,
          branch: s.repoBranch!,
          directory: s.directory,
        );
        if (remote == null) continue;
        final remoteHash = sha256.convert(utf8.encode(remote)).toString();
        if (remoteHash != s.contentHash) {
          updates.add(
            SkillUpdateInfo(
              id: s.id,
              name: s.name,
              currentHash: s.contentHash,
              remoteHash: remoteHash,
            ),
          );
        }
      } catch (e) {
        appLogger.w('[skills] update check failed for ${s.id}: $e');
      }
    }
    return updates;
  }

  Future<Skill> updateSkill(Skill skill) async {
    final origin = skill.effectiveOrigin;
    if (origin?.kind == SkillOriginKind.package) {
      final resolver = await _resolverFor(origin!);
      if (resolver == null) {
        throw SkillInstallException(
          'Skill ${skill.id} source is unavailable',
          code: SkillInstallErrorCode.sourceUnavailable,
        );
      }
      final plan = await resolver.resolvePackage(origin.slug ?? '');
      final backup = await uninstall(skill);
      try {
        return await installPackage(
          PackageInstruction(
            url: plan.downloadUrl,
            sha256: plan.sha256,
            id: skill.id,
            version: plan.version,
            registryId: origin.registryId,
            slug: origin.slug,
          ),
          overwrite: true,
          enabled: skill.enabled,
          installedAt: skill.installedAt,
        );
      } catch (e) {
        try {
          await restoreBackup(backup);
        } catch (_) {}
        rethrow;
      }
    }
    if (skill.repoOwner == null ||
        skill.repoName == null ||
        skill.repoBranch == null) {
      throw SkillInstallException(
        'Skill ${skill.id} has no repo origin to update from',
      );
    }
    final backup = await uninstall(skill);
    try {
      final repo = SkillRepo(
        owner: skill.repoOwner!,
        name: skill.repoName!,
        branch: skill.repoBranch!,
      );
      await repoCache.ensureSynced(repo, force: true);
      final cached = await repoCache.readSkillsFromDisk(repo);
      DiscoverableSkill? match;
      for (final d in cached) {
        if (p.basename(d.directory) == skill.directory) {
          match = d;
          break;
        }
      }
      if (match == null) {
        throw SkillInstallException(
          'Could not locate ${skill.directory} in ${repo.fullName}',
        );
      }
      final files = await _loadSkillFiles(repo, match.directory);
      final fm = parseSkillFrontmatter(
        String.fromCharCodes(files['SKILL.md']!),
      );
      final updated = await installLocal(
        basename: skill.directory,
        files: files,
        repoOwner: skill.repoOwner,
        repoName: skill.repoName,
        repoBranch: skill.repoBranch,
        readmeUrl: skill.readmeUrl,
        name: fm.name,
        description: fm.description,
        overwrite: true,
      );
      return updated;
    } catch (e) {
      try {
        await restoreBackup(backup);
      } catch (_) {}
      rethrow;
    }
  }

  Future<Map<String, Uint8List>> _loadSkillFiles(
    SkillRepo repo,
    String directory,
  ) async {
    var files = await repoCache.readCachedSkillFiles(repo, directory);
    if (files.isNotEmpty) return files;
    await repoCache.ensureSynced(repo);
    files = await repoCache.readCachedSkillFiles(repo, directory);
    if (files.isNotEmpty) return files;
    return fetch.downloadSkillFilesFromNetwork(repo, directory);
  }

  Future<void> _movePath(String src, String dest) async {
    final fs = _storage.fs;
    try {
      await fs.rename(src, dest);
    } on Object {
      await fs.copyTree(source: src, destination: dest);
      await fs.removeRecursive(src);
    }
  }
}
