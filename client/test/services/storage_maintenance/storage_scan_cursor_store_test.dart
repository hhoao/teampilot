import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_cursor.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_cursor_store.dart';

import '../../support/in_memory_filesystem.dart';

class _RecordingFilesystem extends InMemoryFilesystem {
  int atomicWrites = 0;

  @override
  Future<void> atomicWrite(String path, String content) {
    atomicWrites++;
    return super.atomicWrite(path, content);
  }
}

StorageScanCursor _cursor({int bytes = 10}) => StorageScanCursor(
  bytes: bytes,
  logBytes: 4,
  cacheBytes: 2,
  sessionUpdatedAt: 1000,
  runtimeMtimeMs: 2000,
  rewindMtimeMs: 3000,
  scannedAtMs: 4000,
);

void main() {
  const path = '/tp/ui/storage-scan-cursors.json';
  late _RecordingFilesystem fs;
  late JsonStorageScanCursorStore store;

  setUp(() {
    fs = _RecordingFilesystem();
    store = JsonStorageScanCursorStore(fs: fs, filePath: path);
  });

  test('missing file reads as empty', () async {
    expect(await store.readAll(), isEmpty);
  });

  test('saveBatch round-trips every field', () async {
    await store.saveBatch({'w1/s1': _cursor()});

    final loaded = (await store.readAll())['w1/s1']!;
    expect(loaded.bytes, 10);
    expect(loaded.logBytes, 4);
    expect(loaded.cacheBytes, 2);
    expect(loaded.sessionUpdatedAt, 1000);
    expect(loaded.runtimeMtimeMs, 2000);
    expect(loaded.rewindMtimeMs, 3000);
    expect(loaded.scannedAtMs, 4000);
    expect((await fs.readString(path))!, contains('"version": 2'));
  });

  test('a version-1 cache is discarded as empty', () async {
    await fs.writeString(
      path,
      '{"version":1,"sessions":{"w1/s1":{"bytes":10,"logBytes":4,'
      '"cacheBytes":2,"sessionUpdatedAt":1000,"runtimeMtimeMs":2000,'
      '"rewindMtimeMs":3000,"scannedAtMs":4000}}}',
    );

    expect(await store.readAll(), isEmpty);
  });

  test('a version-2 cache is restored', () async {
    await fs.writeString(
      path,
      '{"version":2,"sessions":{"w1/s1":{"bytes":10,"logBytes":4,'
      '"cacheBytes":2,"sessionUpdatedAt":1000,"runtimeMtimeMs":2000,'
      '"rewindMtimeMs":3000,"scannedAtMs":4000}}}',
    );

    final loaded = (await store.readAll())['w1/s1']!;
    expect(loaded.bytes, 10);
    expect(loaded.logBytes, 4);
    expect(loaded.cacheBytes, 2);
  });

  test('a cache without a version is discarded as empty', () async {
    await fs.writeString(
      path,
      '{"sessions":{"w1/s1":{"bytes":10,"logBytes":4,'
      '"cacheBytes":2,"sessionUpdatedAt":1000,"runtimeMtimeMs":2000,'
      '"rewindMtimeMs":3000,"scannedAtMs":4000}}}',
    );

    expect(await store.readAll(), isEmpty);
  });

  test('corrupt JSON reads as empty', () async {
    await fs.writeString(path, 'not json {{{');

    expect(await store.readAll(), isEmpty);
  });

  test('prune drops unknown keys and returns the count', () async {
    await store.saveBatch({'w1/s1': _cursor(), 'w1/s2': _cursor()});

    final removed = await store.prune({'w1/s1'});

    expect(removed, 1);
    expect((await store.readAll()).keys, ['w1/s1']);
  });

  test('a three-session batch writes the file exactly once', () async {
    await store.saveBatch({
      'w1/s1': _cursor(),
      'w1/s2': _cursor(),
      'w1/s3': _cursor(),
    });

    expect(fs.atomicWrites, 1);
    expect((await store.readAll()).length, 3);
  });
}
