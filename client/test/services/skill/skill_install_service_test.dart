import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/storage/app_paths.dart';
import '../../support/test_runtime_context.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';
import 'package:teampilot/services/skill/package/skill_package_resolver.dart';
import 'package:teampilot/services/skill/skill_install_service.dart';
import 'package:teampilot/services/skill/skill_manifest_service.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _PlanResolver implements SkillPackageResolver {
  _PlanResolver(this.version);

  String version;

  @override
  Future<SkillPackageInstallPlan> resolvePackage(String slug) async =>
      SkillPackageInstallPlan(
        version: version,
        downloadUrl: 'https://cdn.example.com/$slug-$version.zip',
      );
}

SkillInstallService _packageService({
  required HomeStorage storage,
  required SkillManifestService manifest,
  required String Function() version,
  required SkillPackageResolver? Function(String id) lookup,
}) {
  final client = MockClient(
    (req) async => http.Response.bytes(
      _zip({
        'SKILL.md': '---\nname: PDF\ndescription: d\n---\n',
        '_meta.json': '{"slug":"pdf","version":"${version()}"}',
      }),
      200,
    ),
  );
  return SkillInstallService(
    storage: storage,
    manifest: manifest,
    packageArchive: SkillPackageArchive(client: client),
    packageResolvers: (id) async => lookup(id),
  );
}

const _pdfStep = PackageInstruction(
  url: 'https://cdn.example.com/pdf-1.0.0.zip',
  id: 'skillHub:pdf',
  version: '1.0.0',
  registryId: 'skillHub',
  slug: 'pdf',
);

void main() {
  late Directory tmp;
  late HomeStorage storage;
  late SkillManifestService manifest;
  late SkillInstallService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('skill_install_test_');
    final paths = AppPaths(tmp.path);
    installTestHomeStorage(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
      ),
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    storage = HomeStorage.forTesting(
      filesystem: LocalFilesystem(
        pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
      ),
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    manifest = SkillManifestService(rootDir: tmp.path, storage: storage);
    svc = SkillInstallService(manifest: manifest, storage: storage);
  });

  tearDown(() {
    resetTestHomeStorage();
    AppPathsBootstrapper.resetForTesting();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Map<String, Uint8List> fooPayload() => {
    'SKILL.md': Uint8List.fromList(
      '---\nname: foo\ndescription: d\n---\nbody'.codeUnits,
    ),
    'extras/x.txt': Uint8List.fromList('hello'.codeUnits),
  };

  test('installLocal writes files and inserts manifest entry', () async {
    final s = await svc.installLocal(
      basename: 'foo',
      files: fooPayload(),
      repoOwner: null,
      repoName: null,
      repoBranch: null,
      readmeUrl: null,
      name: 'foo',
      description: 'd',
    );
    expect(s.id, 'local:foo');
    expect(
      File(p.join(tmp.path, 'skills/installed/foo/SKILL.md')).existsSync(),
      isTrue,
    );
    expect(
      File(p.join(tmp.path, 'skills/installed/foo/extras/x.txt')).existsSync(),
      isTrue,
    );
    final installed = await manifest.loadSkills();
    expect(installed.single.id, 'local:foo');
  });

  test('installLocal without overwrite throws when target exists', () async {
    await svc.installLocal(
      basename: 'foo',
      files: fooPayload(),
      repoOwner: null,
      repoName: null,
      repoBranch: null,
      readmeUrl: null,
      name: 'foo',
      description: 'd',
    );
    expect(
      () => svc.installLocal(
        basename: 'foo',
        files: fooPayload(),
        repoOwner: null,
        repoName: null,
        repoBranch: null,
        readmeUrl: null,
        name: 'foo',
        description: 'd',
      ),
      throwsA(isA<SkillInstallException>()),
    );
  });

  test('uninstall moves files to backups and removes manifest row', () async {
    final s = await svc.installLocal(
      basename: 'foo',
      files: fooPayload(),
      repoOwner: null,
      repoName: null,
      repoBranch: null,
      readmeUrl: null,
      name: 'foo',
      description: 'd',
    );
    final backup = await svc.uninstall(s);
    expect(
      Directory(p.join(tmp.path, 'skills/installed/foo')).existsSync(),
      isFalse,
    );
    expect(Directory(backup.backupPath).existsSync(), isTrue);
    expect((await manifest.loadSkills()), isEmpty);
    expect((await manifest.loadBackups()).single.backupId, backup.backupId);
  });

  test('restoreBackup moves payload back and reinserts manifest', () async {
    final s = await svc.installLocal(
      basename: 'foo',
      files: fooPayload(),
      repoOwner: null,
      repoName: null,
      repoBranch: null,
      readmeUrl: null,
      name: 'foo',
      description: 'd',
    );
    final backup = await svc.uninstall(s);
    final restored = await svc.restoreBackup(backup);
    expect(restored.id, s.id);
    expect(
      Directory(p.join(tmp.path, 'skills/installed/foo')).existsSync(),
      isTrue,
    );
    expect(Directory(backup.backupPath).existsSync(), isFalse);
    expect((await manifest.loadBackups()), isEmpty);
    expect((await manifest.loadSkills()).single.id, s.id);
  });

  test('scanUnmanaged finds skill dirs not in manifest', () async {
    Directory(
      p.join(tmp.path, 'skills/installed/orphan'),
    ).createSync(recursive: true);
    File(
      p.join(tmp.path, 'skills/installed/orphan/SKILL.md'),
    ).writeAsStringSync('---\nname: orphan\ndescription: yes\n---\n');
    final scanned = await svc.scanUnmanaged();
    expect(scanned.single.directory, 'orphan');
    expect(scanned.single.name, 'orphan');
  });

  test('importUnmanaged inserts manifest rows', () async {
    Directory(
      p.join(tmp.path, 'skills/installed/orphan'),
    ).createSync(recursive: true);
    File(
      p.join(tmp.path, 'skills/installed/orphan/SKILL.md'),
    ).writeAsStringSync('---\nname: orphan\ndescription: yes\n---\n');
    final scanned = await svc.scanUnmanaged();
    final added = await svc.importUnmanaged(scanned);
    expect(added.single.id, 'local:orphan');
    expect((await manifest.loadSkills()).single.id, 'local:orphan');
  });

  test('checkUpdates compares package versions with semver', () async {
    final resolver = _PlanResolver('1.0.0');
    final pkg = _packageService(
      storage: storage,
      manifest: manifest,
      version: () => resolver.version,
      lookup: (id) => id == 'skillHub' ? resolver : null,
    );
    final installed = await pkg.installPackage(_pdfStep);

    resolver.version = '1.0.0';
    expect(await pkg.checkUpdates([installed]), isEmpty);

    resolver.version = '1.1.0';
    final updates = await pkg.checkUpdates([installed]);
    expect(updates.single.remoteHash, '1.1.0');
    expect(updates.single.currentVersion, '1.0.0');
    expect(updates.single.remoteVersion, '1.1.0');
  });

  test('updateSkill keeps enabled and installedAt and bumps version', () async {
    final resolver = _PlanResolver('1.0.0');
    final pkg = _packageService(
      storage: storage,
      manifest: manifest,
      version: () => resolver.version,
      lookup: (id) => id == 'skillHub' ? resolver : null,
    );
    final installed = await pkg.installPackage(_pdfStep);
    await manifest.upsertSkill(installed.copyWith(enabled: false));

    resolver.version = '1.1.0';
    final updated = await pkg.updateSkill(
      (await manifest.loadSkills()).single,
    );
    expect(updated.enabled, isFalse);
    expect(updated.installedAt, installed.installedAt);
    expect(updated.origin?.version, '1.1.0');
  });

  test('checkUpdates skips package skills whose source is unavailable',
      () async {
    final pkg = SkillInstallService(
      storage: storage,
      manifest: manifest,
      packageResolvers: (_) async => null,
    );
    final installed = Skill(
      id: 'skillHub:pdf',
      name: 'PDF',
      description: '',
      directory: 'skillHub-pdf',
      origin: const SkillOrigin.package(
        registryId: 'skillHub',
        slug: 'pdf',
        version: '1.0.0',
      ),
      installedAt: 1,
      updatedAt: 1,
    );
    expect(await pkg.checkUpdates([installed]), isEmpty);
  });
}
