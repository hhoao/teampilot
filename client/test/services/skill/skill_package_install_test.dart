import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';
import 'package:teampilot/services/skill/skill_install_service.dart';
import 'package:teampilot/services/skill/skill_manifest_service.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../../support/test_runtime_context.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// [LocalFilesystem] whose writes can be made to fail to simulate an I/O error
/// mid-install (after the original directory has been moved aside).
class _FailingWriteFilesystem extends LocalFilesystem {
  _FailingWriteFilesystem({super.pathContext});

  bool failWrites = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (failWrites) {
      throw FileSystemException('simulated write failure', path);
    }
    await super.writeBytes(path, bytes);
  }
}

void main() {
  late Directory tmp;
  late _FailingWriteFilesystem fs;
  late HomeStorage storage;
  late SkillManifestService manifest;
  late SkillInstallService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('skill_pkg_install_');
    final paths = AppPaths(tmp.path);
    fs = _FailingWriteFilesystem(
      pathContext: AppPaths.pathContextForDataRoot(paths.basePath),
    );
    installTestHomeStorage(
      filesystem: fs,
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: paths,
      home: tmp.path,
      cwd: tmp.path,
    );
    manifest = SkillManifestService(rootDir: tmp.path, storage: storage);
    svc = SkillInstallService(
      storage: storage,
      manifest: manifest,
      packageArchive: SkillPackageArchive(
        client: MockClient(
          (_) async => http.Response.bytes(
            _zip({
              'SKILL.md': '---\nname: PDF\ndescription: d\n---\n',
              '_meta.json': '{"slug":"pdf","version":"1.0.0"}',
            }),
            200,
          ),
        ),
      ),
    );
  });

  tearDown(() {
    resetTestHomeStorage();
    AppPathsBootstrapper.resetForTesting();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('installPackage writes files and persists package origin', () async {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.0.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    final skill = await svc.installPackage(step);
    expect(skill.id, 'skillHub:pdf');
    expect(skill.directory, 'skillHub-pdf');
    expect(skill.name, 'PDF');
    expect(skill.origin?.kind, SkillOriginKind.package);
    expect(skill.origin?.version, '1.0.0');
    final installed = await manifest.loadSkills();
    expect(installed.single.id, 'skillHub:pdf');
  });

  test('installPackage without overwrite refuses to clobber', () async {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.0.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    await svc.installPackage(step);
    await expectLater(
      svc.installPackage(step),
      throwsA(isA<SkillInstallException>()),
    );
  });

  test(
    'installPackage rejects traversal ids and leaves the skills dir intact',
    () async {
      final skillsDir = await manifest.resolveSkillsDir();
      await Directory(skillsDir).create(recursive: true);
      final sentinel = File('$skillsDir/keep.txt')..writeAsStringSync('keep');
      for (final badId in ['..', '.']) {
        await expectLater(
          svc.installPackage(
            PackageInstruction(
              url: 'https://cdn.example.com/pdf.zip',
              id: badId,
              version: '1.0.0',
              registryId: 'skillHub',
              slug: 'pdf',
            ),
            overwrite: true,
          ),
          throwsA(
            isA<SkillPackageException>().having(
              (e) => e.code,
              'code',
              SkillPackageErrorCode.invalidArchive,
            ),
          ),
        );
      }
      expect(Directory(skillsDir).existsSync(), isTrue);
      expect(sentinel.existsSync(), isTrue);
      expect(sentinel.readAsStringSync(), 'keep');
    },
  );

  test('overwrite failure restores the original skill directory', () async {
    const step = PackageInstruction(
      url: 'https://cdn.example.com/pdf.zip',
      id: 'skillHub:pdf',
      version: '1.0.0',
      registryId: 'skillHub',
      slug: 'pdf',
    );
    final first = await svc.installPackage(step);
    final skillsDir = await manifest.resolveSkillsDir();
    final skillDir = Directory('$skillsDir/${first.directory}');
    final skillMd = File('$skillsDir/${first.directory}/SKILL.md');
    expect(skillDir.existsSync(), isTrue);
    final original = skillMd.readAsStringSync();

    fs.failWrites = true;
    await expectLater(
      svc.installPackage(step, overwrite: true),
      throwsA(isA<FileSystemException>()),
    );
    fs.failWrites = false;

    // The original directory survived the failed replace, and is re-registered.
    expect(skillDir.existsSync(), isTrue);
    expect(skillMd.readAsStringSync(), original);
    final installed = await manifest.loadSkills();
    expect(installed.single.id, 'skillHub:pdf');
  });

  test('installPackage decodes non-ASCII frontmatter as UTF-8', () async {
    final utf8Svc = SkillInstallService(
      storage: storage,
      manifest: manifest,
      packageArchive: SkillPackageArchive(
        client: MockClient(
          (_) async => http.Response.bytes(
            _zip({'SKILL.md': '---\nname: 咖啡\ndescription: d\n---\n'}),
            200,
          ),
        ),
      ),
    );
    final skill = await utf8Svc.installPackage(
      const PackageInstruction(
        url: 'https://cdn.example.com/cafe.zip',
        id: 'skillHub:cafe',
        version: '1.0.0',
        registryId: 'skillHub',
        slug: 'cafe',
      ),
    );
    expect(skill.name, '咖啡');
  });
}
