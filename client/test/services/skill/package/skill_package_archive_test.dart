import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:teampilot/services/skill/package/skill_package_archive.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.addFile(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('extracts a root SKILL.md and drops _meta.json', () {
    final files = SkillPackageArchive().extract(
      _zip({
        'SKILL.md': '---\nname: pdf\n---\n',
        'README.md': 'readme',
        '_meta.json': '{"slug":"pdf","version":"1.0.0"}',
      }),
      expectedSlug: 'pdf',
      expectedVersion: '1.0.0',
    );
    expect(files.keys, containsAll(['SKILL.md', 'README.md']));
    expect(files.containsKey('_meta.json'), isFalse);
  });

  test('unwraps a single nested root directory', () {
    final files = SkillPackageArchive().extract(
      _zip({
        'pdf-1.0.0/SKILL.md': '---\nname: pdf\n---\n',
        'pdf-1.0.0/docs/a.md': 'a',
      }),
    );
    expect(files.keys, containsAll(['SKILL.md', 'docs/a.md']));
  });

  test('rejects zip-slip and absolute entries', () {
    final archive = SkillPackageArchive();
    expect(
      () => archive.extract(_zip({'SKILL.md': 'x', '../evil.md': 'e'})),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.invalidArchive,
        ),
      ),
    );
    expect(
      () => archive.extract(_zip({'SKILL.md': 'x', '/abs.md': 'e'})),
      throwsA(isA<SkillPackageException>()),
    );
  });

  test('rejects missing SKILL.md and ambiguous roots', () {
    final archive = SkillPackageArchive();
    expect(
      () => archive.extract(_zip({'README.md': 'r'})),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.missingSkillMd,
        ),
      ),
    );
    expect(
      () => archive.extract(_zip({'a/SKILL.md': 'x', 'b/SKILL.md': 'y'})),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.invalidArchive,
        ),
      ),
    );
  });

  test('rejects _meta.json slug or version mismatches', () {
    final bytes = _zip({
      'SKILL.md': 'x',
      '_meta.json': '{"slug":"other","version":"1.0.0"}',
    });
    expect(
      () => SkillPackageArchive().extract(bytes, expectedSlug: 'pdf'),
      throwsA(isA<SkillPackageException>()),
    );
  });

  test('fetch verifies sha256 and rejects http URLs', () async {
    final zip = _zip({'SKILL.md': 'x'});
    final client = MockClient((req) async => http.Response.bytes(zip, 200));
    final archive = SkillPackageArchive(client: client);
    await expectLater(
      archive.fetch(url: 'https://cdn.example.com/x.zip', sha256: 'deadbeef'),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.hashMismatch,
        ),
      ),
    );
    await expectLater(
      archive.fetch(url: 'http://cdn.example.com/x.zip'),
      throwsA(isA<SkillPackageException>()),
    );
  });

  test('rejects an entry whose declared size exceeds the limit', () {
    final archive = Archive();
    final entry = ArchiveFile.bytes('SKILL.md', [1, 2, 3]);
    entry.size = SkillPackageArchive.maxFileBytes + 1;
    archive.addFile(entry);
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    expect(
      () => SkillPackageArchive().extract(bytes),
      throwsA(
        isA<SkillPackageException>().having(
          (e) => e.code,
          'code',
          SkillPackageErrorCode.tooLarge,
        ),
      ),
    );
  });

  test('fetch follows an https to https redirect', () async {
    final client = MockClient((req) async {
      if (req.url.toString() == 'https://cdn.example.com/x.zip') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://cdn.example.com/real.zip'},
        );
      }
      return http.Response.bytes(_zip({'SKILL.md': 'x'}), 200);
    });
    final files = await SkillPackageArchive(
      client: client,
    ).fetch(url: 'https://cdn.example.com/x.zip');
    expect(files.keys, contains('SKILL.md'));
  });

  test('fetch rejects an https to http redirect', () async {
    var hitInsecure = false;
    final client = MockClient((req) async {
      if (req.url.toString() == 'https://cdn.example.com/x.zip') {
        return http.Response(
          '',
          302,
          headers: {'location': 'http://evil.example.com/x.zip'},
        );
      }
      hitInsecure = true;
      return http.Response.bytes(_zip({'SKILL.md': 'x'}), 200);
    });
    await expectLater(
      SkillPackageArchive(
        client: client,
      ).fetch(url: 'https://cdn.example.com/x.zip'),
      throwsA(
        isA<SkillPackageException>()
            .having((e) => e.code, 'code', SkillPackageErrorCode.downloadFailed)
            .having((e) => e.message, 'message', contains('redirect')),
      ),
    );
    expect(hitInsecure, isFalse);
  });
}
