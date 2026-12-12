import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage_maintenance/directory_sizer.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_cursor.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_cursor_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

import '../../support/in_memory_filesystem.dart';
import 'storage_test_specs.dart';

/// In-memory plane that can report directory mtimes (used by the reuse rule).
class _MtimeFilesystem extends InMemoryFilesystem {
  final Map<String, int> mtimes = {};

  @override
  Future<FsStat> stat(String path) async {
    final base = await super.stat(path);
    final mtime = mtimes[path];
    return FsStat(
      kind: base.kind,
      size: base.size,
      mtime: mtime == null
          ? base.mtime
          : DateTime.fromMillisecondsSinceEpoch(mtime),
    );
  }
}

/// Records which session roots the scan actually walked.
class _RecordingSizer extends DirectorySizer {
  _RecordingSizer({this.onCall});

  final void Function(int call)? onCall;
  final List<String> roots = [];

  @override
  Future<TreeMeasure> measure(
    Filesystem fs,
    String root, {
    bool Function()? isCancelled,
    void Function(TreeMeasure progress)? onProgress,
    void Function(String relativePath, int bytes)? onFile,
  }) {
    roots.add(root);
    onCall?.call(roots.length);
    return super.measure(
      fs,
      root,
      isCancelled: isCancelled,
      onProgress: onProgress,
      onFile: onFile,
    );
  }
}

class _CountingCursorStore extends JsonStorageScanCursorStore {
  _CountingCursorStore({required super.fs, required super.filePath});

  int batches = 0;

  @override
  Future<void> saveBatch(Map<String, StorageScanCursor> cursors) {
    batches++;
    return super.saveBatch(cursors);
  }
}

class _FakeCatalog implements SessionCatalogPort {
  _FakeCatalog(this.sessionsByWorkspace);

  final Map<String, List<AppSession>> sessionsByWorkspace;
  final List<String> deleted = [];

  @override
  Future<List<Workspace>> loadWorkspaces() async => [
    for (final id in sessionsByWorkspace.keys)
      Workspace(workspaceId: id, display: id, createdAt: 0),
  ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      sessionsByWorkspace[workspaceId] ?? const [];

  @override
  Future<void> deleteSession(String sessionId) async => deleted.add(sessionId);
}

/// Claims to be a remote plane; everything else behaves in memory.
class _RemoteFilesystem extends InMemoryFilesystem {
  @override
  bool get isRemote => true;
}

AppSession _appSession({
  required String id,
  required String workspaceId,
  int updatedAt = 1000,
  bool pinned = false,
}) {
  return AppSession(
    sessionId: id,
    workspaceId: workspaceId,
    display: 'Session $id',
    createdAt: updatedAt,
    updatedAt: updatedAt,
    pinned: pinned,
  );
}

void main() {
  const root = '/root';
  late _MtimeFilesystem fs;
  late HomeStorage storage;

  StorageScanService service({
    required _FakeCatalog catalog,
    StorageScanCursorStore? store,
    DirectorySizer? sizer,
    DateTime Function()? clock,
  }) {
    return StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
      sizer: sizer ?? const DirectorySizer(),
      rules: testStorageRules,
      cursorStore: store,
      clock: clock ?? DateTime.now,
    );
  }

  JsonStorageScanCursorStore cursorStore() => JsonStorageScanCursorStore(
    fs: fs,
    filePath: storage.paths.storageScanCursorsJson,
  );

  setUp(() async {
    fs = _MtimeFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
      'aaaa',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/opencode/cache/x.bin',
      'bb',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/session.json',
      '{}',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/rewind/objects/p',
      'ccccc',
    );
  });

  test('splits session bytes into log and cache categories', () async {
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
      rules: testStorageRules,
    );

    final usage = await service.scan();

    expect(usage.sessionCount, 1);
    expect(usage.measurable, isTrue);
    expect(usage.totalBytes, 4 + 2 + 2 + 5);
    expect(usage.runtimeLogBytes, 4);
    expect(usage.cliCacheBytes, 2);
    expect(
      usage.sessions.single.ref.dir,
      '$root/workspace/workspaces/w1/sessions/s1',
    );
  });

  test('marks busy sessions and keeps pinned ones out of candidates', () async {
    final catalog = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1', updatedAt: 10),
        _appSession(id: 's2', workspaceId: 'w1', pinned: true),
      ],
    });
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s2/runtime/a.log',
      'x',
    );
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (id) => id == 's1',
      rules: testStorageRules,
    );

    final usage = await service.scan();
    final now = DateTime.fromMillisecondsSinceEpoch(10 * 1000);

    expect(
      usage.sessions.firstWhere((s) => s.ref.sessionId == 's1').ref.running,
      isTrue,
    );
    expect(usage.oldSessionCandidates(0, now: now), isEmpty);
  });

  test('remote planes report counts without measuring bytes', () async {
    final remoteFs = _RemoteFilesystem();
    await remoteFs.writeString(
      '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
      'aaaa',
    );
    final remote = HomeStorage.forTesting(
      filesystem: remoteFs,
      paths: const AppPaths(root),
    );
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final service = StorageScanService(
      storage: remote,
      catalog: catalog,
      isBusy: (_) => false,
      rules: testStorageRules,
    );

    final usage = await service.scan();

    expect(usage.measurable, isFalse);
    expect(usage.sessionCount, 1);
    expect(usage.totalBytes, 0);
  });

  test('reports progress per session', () async {
    final catalog = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1'),
        _appSession(id: 's2', workspaceId: 'w1'),
      ],
    });
    final service = StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: (_) => false,
      rules: testStorageRules,
    );
    final progress = <int>[];

    await service.scan(onProgress: (p) => progress.add(p.done));

    expect(progress.last, 2);
  });

  test(
    'emits enumerating per workspace then measuring from done == 0',
    () async {
      final catalog = _FakeCatalog({
        'w1': [_appSession(id: 's1', workspaceId: 'w1')],
        'w2': [_appSession(id: 's2', workspaceId: 'w2')],
      });
      final service = StorageScanService(
        storage: storage,
        catalog: catalog,
        isBusy: (_) => false,
        rules: testStorageRules,
      );
      final events = <StorageScanProgress>[];

      await service.scan(onProgress: events.add);

      final enumerating = [
        for (final event in events)
          if (event.stage == StorageScanStage.enumerating) event,
      ];
      final measuring = [
        for (final event in events)
          if (event.stage == StorageScanStage.measuring) event,
      ];
      expect(enumerating.map((event) => event.done), orderedEquals([0, 1, 2]));
      expect(enumerating.every((event) => event.total == 2), isTrue);
      // A zero-progress measuring event lands before the first session so the
      // header can show 0/N immediately.
      expect(measuring.first.done, 0);
      expect(measuring.first.total, 2);
      expect(measuring.last.done, 2);
    },
  );

  test('reuses an unchanged, idle session from the cursor store', () async {
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final store = cursorStore();
    final first = _RecordingSizer();

    final firstUsage = await service(
      catalog: catalog,
      store: store,
      sizer: first,
    ).scan();
    expect(firstUsage.cacheHits, 0);
    expect(first.roots, ['$root/workspace/workspaces/w1/sessions/s1']);

    final second = _RecordingSizer();
    final secondUsage = await service(
      catalog: catalog,
      store: store,
      sizer: second,
    ).scan();

    expect(secondUsage.cacheHits, 1);
    expect(second.roots, isEmpty);
    expect(secondUsage.totalBytes, firstUsage.totalBytes);
  });

  test('re-measures a session whose runtime mtime changed', () async {
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final store = cursorStore();
    await service(catalog: catalog, store: store).scan();
    fs.mtimes['$root/workspace/workspaces/w1/sessions/s1/runtime'] = 123456;

    final sizer = _RecordingSizer();
    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
    ).scan();

    expect(usage.cacheHits, 0);
    expect(sizer.roots, ['$root/workspace/workspaces/w1/sessions/s1']);
  });

  test('always re-measures a session updated within the last 2 days', () async {
    var now = DateTime.utc(2026, 12, 12, 12);
    final recent = now
        .subtract(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1', updatedAt: recent)],
    });
    final store = cursorStore();
    await service(catalog: catalog, store: store, clock: () => now).scan();

    // Past the 10-minute freshness window but still inside the 48-hour idle
    // window: the cursor must not be reused.
    now = now.add(const Duration(minutes: 20));
    final sizer = _RecordingSizer();
    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
      clock: () => now,
    ).scan();

    expect(usage.cacheHits, 0);
    expect(sizer.roots, isNotEmpty);
  });

  test(
    'reports cached sessions before the first measurement completes',
    () async {
      final catalog = _FakeCatalog({
        'w1': [
          _appSession(id: 's1', workspaceId: 'w1'),
          _appSession(id: 's2', workspaceId: 'w1'),
        ],
      });
      await fs.writeString(
        '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log',
        'aaaaaaaaaa',
      );
      final store = cursorStore();
      await store.saveBatch({
        'w1/s2': StorageScanCursor(
          bytes: 7,
          logBytes: 3,
          cacheBytes: 2,
          sessionUpdatedAt: 1000,
          runtimeMtimeMs: 0,
          rewindMtimeMs: 0,
          scannedAtMs: 1,
        ),
      });
      final events = <StorageScanProgress>[];

      final usage = await service(
        catalog: catalog,
        store: store,
      ).scan(onProgress: events.add);

      final measuring = [
        for (final event in events)
          if (event.stage == StorageScanStage.measuring) event,
      ];
      final firstPositive = measuring.firstWhere((event) => event.done > 0);
      // The cached session is s2 (7 bytes) and is reported before s1's 10 bytes
      // have been walked, so its bytes are the first ones counted.
      expect(firstPositive.fromCache, isTrue);
      expect(firstPositive.bytes, 7);
      var previous = 0;
      for (final event in measuring) {
        expect(event.done, greaterThanOrEqualTo(previous));
        previous = event.done;
      }
      expect(measuring.last.done, 2);
      expect(usage.sessionCount, 2);
    },
  );

  test(
    'keeps the enumeration order when measurement runs cached-first',
    () async {
      final catalog = _FakeCatalog({
        'w1': [
          _appSession(id: 's1', workspaceId: 'w1'),
          _appSession(id: 's2', workspaceId: 'w1'),
        ],
      });
      final store = cursorStore();
      await store.saveBatch({
        'w1/s2': StorageScanCursor(
          bytes: 7,
          logBytes: 3,
          cacheBytes: 2,
          sessionUpdatedAt: 1000,
          runtimeMtimeMs: 0,
          rewindMtimeMs: 0,
          scannedAtMs: 1,
        ),
      });

      final usage = await service(catalog: catalog, store: store).scan();

      expect(
        [for (final session in usage.sessions) session.ref.sessionId],
        ['s1', 's2'],
      );
    },
  );

  test('reuses a cursor inside the 10-minute freshness window', () async {
    final now = DateTime.utc(2026, 12, 12, 12);
    final updatedAt = now
        .subtract(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1', updatedAt: updatedAt)],
    });
    final store = cursorStore();
    await store.saveBatch({
      'w1/s1': StorageScanCursor(
        bytes: 42,
        logBytes: 10,
        cacheBytes: 5,
        sessionUpdatedAt: updatedAt,
        runtimeMtimeMs: 0,
        rewindMtimeMs: 0,
        scannedAtMs: now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      ),
    });
    final sizer = _RecordingSizer();

    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
      clock: () => now,
    ).scan();

    expect(usage.cacheHits, 1);
    expect(usage.totalBytes, 42);
    expect(sizer.roots, isEmpty);
  });

  test('re-measures once the cursor leaves the 10-minute window', () async {
    final now = DateTime.utc(2026, 12, 12, 12);
    final updatedAt = now
        .subtract(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1', updatedAt: updatedAt)],
    });
    final store = cursorStore();
    await store.saveBatch({
      'w1/s1': StorageScanCursor(
        bytes: 42,
        logBytes: 10,
        cacheBytes: 5,
        sessionUpdatedAt: updatedAt,
        runtimeMtimeMs: 0,
        rewindMtimeMs: 0,
        scannedAtMs: now
            .subtract(const Duration(minutes: 20))
            .millisecondsSinceEpoch,
      ),
    });
    final sizer = _RecordingSizer();

    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
      clock: () => now,
    ).scan();

    expect(usage.cacheHits, 0);
    expect(sizer.roots, ['$root/workspace/workspaces/w1/sessions/s1']);
  });

  test('force ignores the freshness window', () async {
    final now = DateTime.utc(2026, 12, 12, 12);
    final updatedAt = now
        .subtract(const Duration(hours: 1))
        .millisecondsSinceEpoch;
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1', updatedAt: updatedAt)],
    });
    final store = cursorStore();
    await store.saveBatch({
      'w1/s1': StorageScanCursor(
        bytes: 42,
        logBytes: 10,
        cacheBytes: 5,
        sessionUpdatedAt: updatedAt,
        runtimeMtimeMs: 0,
        rewindMtimeMs: 0,
        scannedAtMs: now
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      ),
    });
    final sizer = _RecordingSizer();

    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
      clock: () => now,
    ).scan(force: true);

    expect(usage.cacheHits, 0);
    expect(sizer.roots, ['$root/workspace/workspaces/w1/sessions/s1']);
  });

  test('force ignores every persisted cursor', () async {
    final catalog = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    final store = cursorStore();
    await service(catalog: catalog, store: store).scan();

    final sizer = _RecordingSizer();
    final usage = await service(
      catalog: catalog,
      store: store,
      sizer: sizer,
    ).scan(force: true);

    expect(usage.cacheHits, 0);
    expect(sizer.roots, ['$root/workspace/workspaces/w1/sessions/s1']);
  });

  test('resumes a cancelled scan from its saved cursor', () async {
    final catalog = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1'),
        _appSession(id: 's2', workspaceId: 'w1'),
      ],
    });
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s2/runtime/codex/logs/b.log',
      'bb',
    );
    final store = cursorStore();
    var cancelled = false;
    final cancelling = _RecordingSizer(
      onCall: (call) {
        if (call >= 2) cancelled = true;
      },
    );

    final first = await service(
      catalog: catalog,
      store: store,
      sizer: cancelling,
    ).scan(isCancelled: () => cancelled);
    expect(first.cacheHits, 0);

    final resume = _RecordingSizer();
    final second = await service(
      catalog: catalog,
      store: store,
      sizer: resume,
    ).scan();

    expect(second.sessionCount, 2);
    expect(second.cacheHits, 1);
    expect(resume.roots, ['$root/workspace/workspaces/w1/sessions/s2']);
  });

  test('prunes cursors for sessions no longer on disk', () async {
    final two = _FakeCatalog({
      'w1': [
        _appSession(id: 's1', workspaceId: 'w1'),
        _appSession(id: 's2', workspaceId: 'w1'),
      ],
    });
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/s2/runtime/codex/logs/b.log',
      'bb',
    );
    final store = cursorStore();
    await service(catalog: two, store: store).scan();

    await fs.removeRecursive('$root/workspace/workspaces/w1/sessions/s2');
    final one = _FakeCatalog({
      'w1': [_appSession(id: 's1', workspaceId: 'w1')],
    });
    await service(catalog: one, store: store).scan();

    expect((await store.readAll()).keys, ['w1/s1']);
  });

  test('flushes cursors every 25 measured sessions', () async {
    final catalog = _FakeCatalog({
      'w1': [
        for (var i = 0; i < 30; i++) _appSession(id: 's$i', workspaceId: 'w1'),
      ],
    });
    final store = _CountingCursorStore(
      fs: fs,
      filePath: storage.paths.storageScanCursorsJson,
    );

    final usage = await service(catalog: catalog, store: store).scan();

    expect(usage.sessionCount, 30);
    expect(store.batches, 2);
  });
}
