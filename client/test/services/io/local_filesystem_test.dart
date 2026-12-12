import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/io/local_filesystem.dart';

void main() {
  late Directory root;
  late LocalFilesystem fs;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('teampilot_local_fs_');
    fs = LocalFilesystem(pathContext: p.context);
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('rename moves a file', () async {
    final from = p.join(root.path, 'a.txt');
    final to = p.join(root.path, 'b.txt');
    await fs.writeString(from, 'hello');

    await fs.rename(from, to);

    expect(await File(from).exists(), isFalse);
    expect(await fs.readString(to), 'hello');
  });

  test('rename moves a directory tree', () async {
    final from = p.join(root.path, 'repo');
    final to = p.join(root.path, 'repo.bak');
    await fs.ensureDir(p.join(from, 'files', 'skill-a'));
    await fs.writeString(p.join(from, 'meta.json'), '{}');
    await fs.writeBytes(p.join(from, 'files', 'skill-a', 'SKILL.md'), [
      1,
      2,
      3,
    ]);

    await fs.rename(from, to);

    expect(await Directory(from).exists(), isFalse);
    expect((await fs.stat(p.join(to, 'meta.json'))).isFile, isTrue);
    expect(
      (await fs.stat(p.join(to, 'files', 'skill-a', 'SKILL.md'))).isFile,
      isTrue,
    );
  });

  test('ensureDir is a no-op when path is an existing symlink', () async {
    final target = p.join(root.path, 'target');
    final link = p.join(root.path, 'link');
    await fs.ensureDir(target);
    await Link(link).create(target);

    await expectLater(fs.ensureDir(link), completes);
    expect(Link(link).existsSync(), isTrue);
  });

  test(
    'createSymlink is idempotent and does not delete the target contents',
    () async {
      final target = p.join(root.path, 'pool', 'skill-a');
      await fs.ensureDir(target);
      await fs.writeString(p.join(target, 'SKILL.md'), '# skill');

      final link = p.join(root.path, 'links', 'skill-a');
      expect(await fs.createSymlink(target: target, linkPath: link), isTrue);
      // Second create must take the already-points-to fast path: the link is
      // NOT removed and recreated (a recreate costs a junction op and briefly
      // makes the path vanish for concurrent readers).
      expect(await fs.createSymlink(target: target, linkPath: link), isTrue);

      final stat = await fs.stat(p.join(link, 'SKILL.md'));
      expect(stat.isFile, isTrue, reason: 'link must resolve to the target');
      expect((await fs.stat(p.join(target, 'SKILL.md'))).isFile, isTrue);
      expect(
        await fs.readSymlinkTarget(link),
        isNotNull,
        reason: 'junction/symlink target must be readable back',
      );
    },
  );

  test(
    'createSymlink replaces a link that points at the wrong target',
    () async {
      final targetA = p.join(root.path, 'a');
      final targetB = p.join(root.path, 'b');
      await fs.ensureDir(targetA);
      await fs.ensureDir(targetB);
      final link = p.join(root.path, 'links', 'l');
      await fs.createSymlink(target: targetA, linkPath: link);

      await fs.createSymlink(target: targetB, linkPath: link);

      final stat = await fs.stat(link);
      expect(stat.exists, isTrue);
      final resolved = await fs.resolveSymlink(p.join(link, '.'));
      expect(resolved, isNotNull);
      // macOS realpath expands /var → /private/var; compare canonical paths.
      final canonicalB = await File(targetB).resolveSymbolicLinks();
      expect(
        p.equals(p.normalize(resolved!), p.normalize(canonicalB)),
        isTrue,
        reason: 'link must now point at target B',
      );
    },
  );

  test(
    'listDir reports a symlink/junction to a directory as a directory',
    () async {
      final target = p.join(root.path, 'installed', 'brainstorming');
      await fs.ensureDir(target);
      final container = p.join(root.path, 'skills');
      await fs.ensureDir(container);
      await fs.createSymlink(
        target: target,
        linkPath: p.join(container, 'brainstorming'),
      );

      final entries = await fs.listDir(container);

      expect(entries, hasLength(1));
      expect(entries.single.name, 'brainstorming');
      expect(entries.single.isDirectory, isTrue);
    },
  );

  test('rename replaces an existing destination directory', () async {
    final from = p.join(root.path, 'next');
    final to = p.join(root.path, 'current');
    await fs.ensureDir(p.join(to, 'old'));
    await fs.writeString(p.join(to, 'old', 'stale.txt'), 'stale');
    await fs.writeString(p.join(from, 'fresh.txt'), 'fresh');

    await fs.rename(from, to);

    expect(await Directory(from).exists(), isFalse);
    expect(await fs.readString(p.join(to, 'fresh.txt')), 'fresh');
    expect(await File(p.join(to, 'old', 'stale.txt')).exists(), isFalse);
  });

  test(
    'atomicWrite replaces dest when rename hits a sharing violation',
    () async {
      final dest = p.join(root.path, 'registries.json');
      await File(dest).writeAsString('stale', flush: true);
      final denied = LocalFilesystem(
        pathContext: p.context,
        renameFile: (from, to) {
          throw PathAccessException(
            from,
            const OSError('Access denied', 5),
            'Cannot rename file to \'$to\'',
          );
        },
      );

      await denied.atomicWrite(dest, '{"name":"My Skills"}');

      expect(await File(dest).readAsString(), '{"name":"My Skills"}');
      expect(
        Directory(
          root.path,
        ).listSync().where((entity) => entity.path.contains('.tmp.')).toList(),
        isEmpty,
      );
    },
  );

  test(
    'atomicWrite survives concurrent removeRecursive of its parent dir',
    () async {
      // Mirrors session launch: multiple members flush manifests that
      // removeRecursive(plugins) then write .teampilot-member-plugins-stamp.json.
      final dir = p.join(root.path, 'plugins');
      final stamp = p.join(dir, '.teampilot-member-plugins-stamp.json');
      await fs.ensureDir(dir);

      final ops = <Future<void>>[
        for (var i = 0; i < 24; i++) ...[
          () async {
            await fs.removeRecursive(dir);
            await fs.ensureDir(dir);
          }(),
          fs.atomicWrite(stamp, '{"i":$i}'),
        ],
      ];
      await Future.wait(ops);

      expect((await fs.stat(dir)).isDirectory, isTrue);
      final text = await fs.readString(stamp);
      expect(text, isNotNull);
      expect(text, contains('"i":'));
    },
  );

  group('copyTree / copyFile preserve executable bit', () {
    Future<int> modeBits(String path) async {
      final mode = (await File(path).stat()).mode;
      return mode & 0x49; // any exec bit
    }

    test(
      'copyTree keeps an executable file executable and others not',
      () async {
        if (Platform.isWindows) {
          return; // POSIX exec bits are meaningless on Windows
        }
        final src = p.join(root.path, 'src');
        final dest = p.join(root.path, 'dst');
        final hook = p.join(src, 'hooks', 'run-hook.cmd');
        final plain = p.join(src, 'SKILL.md');
        await fs.ensureDir(p.join(src, 'hooks'));
        await fs.writeString(hook, '#!/usr/bin/env bash\n');
        await fs.writeString(plain, 'content');
        await Process.run('chmod', ['+x', hook]);

        await fs.copyTree(source: src, destination: dest);

        expect(
          await modeBits(p.join(dest, 'hooks', 'run-hook.cmd')),
          isNot(equals(0)),
        );
        expect(await modeBits(p.join(dest, 'SKILL.md')), equals(0));
      },
    );

    test(
      'copyFile keeps an executable file executable and others not',
      () async {
        if (Platform.isWindows) {
          return; // POSIX exec bits are meaningless on Windows
        }
        final hook = p.join(root.path, 'hook.sh');
        final plain = p.join(root.path, 'plain.txt');
        await fs.writeString(hook, '#!/usr/bin/env bash\n');
        await fs.writeString(plain, 'content');
        await Process.run('chmod', ['+x', hook]);

        await fs.copyFile(hook, p.join(root.path, 'hook-copy.sh'));
        await fs.copyFile(plain, p.join(root.path, 'plain-copy.txt'));

        expect(
          await modeBits(p.join(root.path, 'hook-copy.sh')),
          isNot(equals(0)),
        );
        expect(await modeBits(p.join(root.path, 'plain-copy.txt')), equals(0));
      },
    );
  });

  test('lstat reports the byte size of a regular file', () async {
    final path = p.join(root.path, 'sized.txt');
    await fs.writeString(path, 'hello world');

    final stat = await fs.lstat(path);

    expect(stat.kind, FsEntityKind.file);
    expect(stat.size, 11);
    expect(stat.mtime, isNotNull);
  });

  test('lstat reports a symlink as a link with no size', () async {
    final target = p.join(root.path, 'target.txt');
    final link = p.join(root.path, 'link.txt');
    await fs.writeString(target, 'hello');
    await fs.createSymlink(target: target, linkPath: link);

    final stat = await fs.lstat(link);

    expect(stat.kind, FsEntityKind.symlink);
    expect(stat.size, isNull);
  });

  test('lstat reports notFound for a missing path', () async {
    final stat = await fs.lstat(p.join(root.path, 'missing.txt'));

    expect(stat.kind, FsEntityKind.notFound);
    expect(stat.exists, isFalse);
  });
}
