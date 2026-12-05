import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/chat/launch/staging/manifest/apply_plan.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/blob_store.dart';
import 'package:teampilot/services/chat/launch/staging/manifest/work_plane_applier.dart';
import 'package:teampilot/services/io/local_filesystem.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, RootedPath, SymlinkTarget;

import '../../../support/in_memory_filesystem.dart';

RootedPath _work(String spelled) =>
    RootedPath.inPlane(spelled, addressing: PathAddressing.posix);

void main() {
  test('writeInline uses atomicWrite', () async {
    final fs = _AtomicWriteRecordingFilesystem();
    await WorkPlaneApplier(
      fs: fs,
      blobs: MemoryBlobStore(),
      workRoot: _work('/w'),
    ).apply(
      ApplyPlan(
        workRoot: _work('/w'),
        ops: [
          ApplyWriteInline(path: _work('/w/a/file.txt'), content: 'content'),
        ],
      ),
    );

    expect(fs.atomicWrites, ['/w/a/file.txt']);
    expect(await fs.readString('/w/a/file.txt'), 'content');
  });

  test('rm then writeBlob leaves file; writeBlob then rm removes it', () async {
    final fs = InMemoryFilesystem();
    final blobs = MemoryBlobStore();
    final bytes = utf8.encode('x');
    final hash = contentSha256Hex(bytes);
    await blobs.put(hash, bytes);
    final root = _work('/w');

    await WorkPlaneApplier(fs: fs, blobs: blobs, workRoot: root).apply(
      ApplyPlan(
        workRoot: root,
        ops: [
          ApplyRemove(_work('/w/a.txt')),
          ApplyWriteBlob(path: _work('/w/a.txt'), sha256: hash),
        ],
      ),
    );
    expect(await fs.readString('/w/a.txt'), 'x');

    await WorkPlaneApplier(fs: fs, blobs: blobs, workRoot: root).apply(
      ApplyPlan(
        workRoot: root,
        ops: [
          ApplyWriteBlob(path: _work('/w/a.txt'), sha256: hash),
          ApplyRemove(_work('/w/a.txt')),
        ],
      ),
    );
    expect((await fs.stat('/w/a.txt')).exists, isFalse);
  });

  test('symlink replaces leftover directory', () async {
    final fs = InMemoryFilesystem();
    await fs.ensureDir('/w/link');
    await fs.writeString('/w/link/stale.txt', 'old');
    await fs.ensureDir('/w/target');
    await WorkPlaneApplier(
      fs: fs,
      blobs: MemoryBlobStore(),
      workRoot: _work('/w'),
    ).apply(
      ApplyPlan(
        workRoot: _work('/w'),
        ops: [
          ApplySymlink(
            linkPath: _work('/w/link'),
            target: SymlinkTarget.parse(
              '/w/target',
              addressing: PathAddressing.posix,
            ),
          ),
        ],
      ),
    );
    expect(await fs.readSymlinkTarget('/w/link'), '/w/target');
  });

  test('writeBlob applies the plan mode on a real checkout', () async {
    if (Platform.isWindows) return;
    final tmp = await Directory.systemTemp.createTemp('work-plane-mode');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    final fs = LocalFilesystem();
    final blobs = MemoryBlobStore();
    final bytes = utf8.encode('secret');
    final hash = contentSha256Hex(bytes);
    await blobs.put(hash, bytes);
    final path = p.join(tmp.path, '.auth', 'user');

    await WorkPlaneApplier(
      fs: fs,
      blobs: blobs,
      workRoot: _work(tmp.path),
    ).apply(
      ApplyPlan(
        workRoot: _work(tmp.path),
        ops: [
          ApplyWriteBlob(
            path: _work(path),
            sha256: hash,
            mode: applyPlanPrivateFileMode,
          ),
        ],
      ),
    );

    expect(File(path).statSync().mode & 0x1ff, applyPlanPrivateFileMode);
  });

  test('middle escape fails closed before applying any ops', () async {
    final fs = InMemoryFilesystem();
    expect(
      () =>
          WorkPlaneApplier(
            fs: fs,
            blobs: MemoryBlobStore(),
            workRoot: _work('/w'),
          ).apply(
            ApplyPlan(
              workRoot: _work('/w'),
              ops: [
                ApplyWriteInline(
                  path: _work('/w/created.txt'),
                  content: 'created',
                ),
                ApplyRemove(_work('/etc/passwd')),
                ApplyWriteInline(path: _work('/w/later.txt'), content: 'later'),
              ],
            ),
          ),
      throwsStateError,
    );
    expect((await fs.stat('/w/created.txt')).exists, isFalse);
    expect((await fs.stat('/w/later.txt')).exists, isFalse);
  });
}

class _AtomicWriteRecordingFilesystem extends InMemoryFilesystem {
  final List<String> atomicWrites = [];

  @override
  Future<void> atomicWrite(String path, String content) {
    atomicWrites.add(path);
    return super.atomicWrite(path, content);
  }
}
