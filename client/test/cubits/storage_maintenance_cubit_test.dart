import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/storage_maintenance_cubit.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_cursor_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';

import '../support/in_memory_filesystem.dart';
import '../services/storage_maintenance/storage_test_specs.dart';

class _Catalog implements SessionCatalogPort {
  _Catalog(this.sessions);

  final List<AppSession> sessions;
  final List<String> deleted = [];
  int loads = 0;

  @override
  Future<List<Workspace>> loadWorkspaces() async => [
    Workspace(workspaceId: 'w1', display: 'w1', createdAt: 0),
  ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async {
    loads++;
    return sessions;
  }

  @override
  Future<void> deleteSession(String sessionId) async => deleted.add(sessionId);
}

/// Counts [StorageScanService.scan] calls and returns a fixed usage, so a
/// cutoff change can be proven to re-derive in memory rather than rescan.
class _CountingScanService extends StorageScanService {
  _CountingScanService({
    required super.storage,
    required super.catalog,
    required super.isBusy,
    required super.rules,
    required this.usage,
  });

  final StorageUsage usage;
  int scans = 0;

  @override
  Future<StorageUsage> scan({
    void Function(StorageScanProgress progress)? onProgress,
    bool Function()? isCancelled,
    bool force = false,
  }) async {
    scans++;
    return usage;
  }
}

/// Records every path handed to [removeRecursive].
class _RecordingFilesystem extends InMemoryFilesystem {
  final List<String> removed = [];

  @override
  Future<void> removeRecursive(String path) async {
    removed.add(path);
    return super.removeRecursive(path);
  }
}

/// Exposes [emit] so a test can put the cubit in a specific phase.
class _TestCubit extends StorageMaintenanceCubit {
  _TestCubit({
    required super.scanService,
    required super.cleanupService,
    required super.settingsStore,
  });

  void seed(StorageMaintenanceState state) => emit(state);
}

void main() {
  const root = '/root';
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/old/runtime/codex/logs/a.log',
      'aaaa',
    );
    await fs.writeString(
      '$root/workspace/workspaces/w1/sessions/keep/runtime/codex/logs/a.log',
      'bbbb',
    );
  });

  ({_TestCubit cubit, _Catalog catalog}) build({
    List<AppSession>? sessions,
    bool Function(String id)? isBusy,
    StorageScanCursorStore? store,
  }) {
    final catalog = _Catalog(
      sessions ??
          [
            AppSession(
              sessionId: 'old',
              workspaceId: 'w1',
              display: 'Old',
              createdAt: 0,
              updatedAt: 0,
            ),
          ],
    );
    final busy = isBusy ?? (_) => false;
    return (
      cubit: _TestCubit(
        scanService: StorageScanService(
          storage: storage,
          catalog: catalog,
          isBusy: busy,
          rules: testStorageRules,
          cursorStore: store,
        ),
        cleanupService: StorageCleanupService(
          storage: storage,
          catalog: catalog,
          isBusy: busy,
          rules: testStorageRules,
        ),
        settingsStore: StorageMaintenanceSettingsStore(storage: storage),
      ),
      catalog: catalog,
    );
  }

  test('load scans and defaults to disposable categories', () async {
    final built = build();

    await built.cubit.load();

    expect(built.cubit.state.phase, StoragePhase.ready);
    expect(built.cubit.state.usage!.sessionCount, 1);
    expect(built.cubit.state.selected, {
      StorageCategory.runtimeLogs,
      StorageCategory.cliCaches,
    });
    expect(built.cubit.state.cutoffDays, 30);
    expect(built.cubit.state.canClean, isTrue);
  });

  test('changing the cutoff re-filters without rescanning', () async {
    final built = build();
    await built.cubit.load();
    final usage = built.cubit.state.usage;

    built.cubit.setCutoffDays(1);

    expect(built.cubit.state.usage, same(usage));
    expect(built.cubit.state.oldSessionCount, 1);
  });

  test(
    'changing the cutoff re-derives log and cache totals without rescanning',
    () async {
      final now = DateTime.now();
      int ago(int days) =>
          now.subtract(Duration(days: days)).millisecondsSinceEpoch;
      final usage = StorageUsage(
        sessions: [
          SessionUsage(
            ref: SessionRef(
              workspaceId: 'w1',
              sessionId: 'old',
              title: 'Old',
              updatedAt: ago(40),
              pinned: false,
              running: false,
              dir: '$root/old',
            ),
            bytes: 100,
            logBytes: 7,
            cacheBytes: 3,
          ),
          SessionUsage(
            ref: SessionRef(
              workspaceId: 'w1',
              sessionId: 'mid',
              title: 'Mid',
              updatedAt: ago(10),
              pinned: false,
              running: false,
              dir: '$root/mid',
            ),
            bytes: 200,
            logBytes: 100,
            cacheBytes: 50,
          ),
        ],
        totalBytes: 300,
        runtimeLogBytes: 107,
        cliCacheBytes: 53,
        measurable: true,
        scannedAt: now,
      );
      final catalog = _Catalog([]);
      final scanService = _CountingScanService(
        storage: storage,
        catalog: catalog,
        isBusy: (_) => false,
        rules: testStorageRules,
        usage: usage,
      );
      final cubit = _TestCubit(
        scanService: scanService,
        cleanupService: StorageCleanupService(
          storage: storage,
          catalog: catalog,
          isBusy: (_) => false,
          rules: testStorageRules,
        ),
        settingsStore: StorageMaintenanceSettingsStore(storage: storage),
      );

      await cubit.load();
      expect(scanService.scans, 1);
      expect(cubit.state.cutoffDays, 30);
      expect(cubit.state.categoryBytes(StorageCategory.runtimeLogs), 7);
      expect(cubit.state.categoryBytes(StorageCategory.cliCaches), 3);

      cubit.setCutoffDays(1);

      expect(scanService.scans, 1);
      expect(cubit.state.categoryBytes(StorageCategory.runtimeLogs), 107);
      expect(cubit.state.categoryBytes(StorageCategory.cliCaches), 53);
    },
  );

  test(
    'cleanup deletes selected sessions and leaves recent logs alone',
    () async {
      final keepLog =
          '$root/workspace/workspaces/w1/sessions/keep/runtime/codex/logs/a.log';
      final built = build(
        sessions: [
          AppSession(
            sessionId: 'old',
            workspaceId: 'w1',
            display: 'Old',
            createdAt: 0,
            updatedAt: 0,
          ),
          AppSession(
            sessionId: 'keep',
            workspaceId: 'w1',
            display: 'Keep',
            createdAt: DateTime.now().millisecondsSinceEpoch,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ],
      );
      await built.cubit.load();
      built.cubit.setCutoffDays(1);
      built.cubit.toggleCategory(StorageCategory.oldSessions, true);

      await built.cubit.runCleanup();

      expect(built.catalog.deleted, ['old']);
      expect(built.cubit.state.lastReport!.deletedSessions, 1);
      // The recent session is outside the retention window, so its logs stay.
      expect((await fs.stat(keepLog)).exists, isTrue);
      expect(built.cubit.state.phase, StoragePhase.ready);
    },
  );

  test(
    'cleanup skips disposable targets of sessions newer than the cutoff',
    () async {
      final recording = _RecordingFilesystem();
      final recStorage = HomeStorage.forTesting(
        filesystem: recording,
        paths: const AppPaths(root),
      );
      const olderLog =
          '$root/workspace/workspaces/w1/sessions/older/runtime/codex/logs/a.log';
      const freshLog =
          '$root/workspace/workspaces/w1/sessions/fresher/runtime/codex/logs/a.log';
      await recording.writeString(olderLog, 'aaaa');
      await recording.writeString(freshLog, 'bbbb');

      final catalog = _Catalog([
        AppSession(
          sessionId: 'older',
          workspaceId: 'w1',
          display: 'Older',
          createdAt: 0,
          updatedAt: 0,
        ),
        AppSession(
          sessionId: 'fresher',
          workspaceId: 'w1',
          display: 'Fresher',
          createdAt: 0,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ]);
      final cubit = _TestCubit(
        scanService: StorageScanService(
          storage: recStorage,
          catalog: catalog,
          isBusy: (_) => false,
          rules: testStorageRules,
        ),
        cleanupService: StorageCleanupService(
          storage: recStorage,
          catalog: catalog,
          isBusy: (_) => false,
          rules: testStorageRules,
        ),
        settingsStore: StorageMaintenanceSettingsStore(storage: recStorage),
      );

      await cubit.load();
      await cubit.runCleanup();

      expect((await recording.stat(olderLog)).exists, isFalse);
      expect((await recording.stat(freshLog)).exists, isTrue);
      expect(
        recording.removed.any((path) => path.contains('/fresher/')),
        isFalse,
      );
      expect(recording.removed.any((path) => path.contains('/older/')), isTrue);
    },
  );

  test('auto switch persists to the home plane', () async {
    final built = build();
    await built.cubit.load();

    await built.cubit.setAutoEnabled(true);

    final saved = await StorageMaintenanceSettingsStore(
      storage: storage,
    ).load();
    expect(saved.autoEnabled, isTrue);
    expect(built.cubit.state.autoEnabled, isTrue);
  });

  test('empty selection disables cleaning', () async {
    final built = build();
    await built.cubit.load();

    built.cubit.toggleCategory(StorageCategory.runtimeLogs, false);
    built.cubit.toggleCategory(StorageCategory.cliCaches, false);

    expect(built.cubit.state.canClean, isFalse);
  });

  test(
    'emits progress through enumeration and ends at done == total',
    () async {
      final built = build(
        sessions: [
          for (final id in ['s1', 's2', 's3'])
            AppSession(
              sessionId: id,
              workspaceId: 'w1',
              display: id,
              createdAt: 0,
              updatedAt: 0,
            ),
        ],
      );
      final states = <StorageScanProgress>[];
      final subscription = built.cubit.stream.listen((state) {
        final progress = state.scanProgress;
        if (progress != null) states.add(progress);
      });

      await built.cubit.load();
      // Bloc's broadcast stream delivers asynchronously; flush the queue before
      // cancelling so the subscription sees the last measuring emit.
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(states.length, greaterThanOrEqualTo(3));
      expect(
        states.any(
          (progress) => progress.stage == StorageScanStage.enumerating,
        ),
        isTrue,
      );
      expect(states.last.done, states.last.total);
      expect(states.last.total, 3);
    },
  );

  test(
    'selectedBytes does not double-count a candidate own logs and caches',
    () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final usage = StorageUsage(
        sessions: [
          SessionUsage(
            ref: const SessionRef(
              workspaceId: 'w1',
              sessionId: 'old',
              title: 'Old',
              updatedAt: 0,
              pinned: false,
              running: false,
              dir: '/root/old',
            ),
            bytes: 100,
            logBytes: 10,
            cacheBytes: 5,
          ),
          SessionUsage(
            ref: SessionRef(
              workspaceId: 'w1',
              sessionId: 'keep',
              title: 'Keep',
              updatedAt: now,
              pinned: false,
              running: false,
              dir: '/root/keep',
            ),
            bytes: 200,
            logBytes: 10,
            cacheBytes: 5,
          ),
        ],
        totalBytes: 300,
        runtimeLogBytes: 20,
        cliCacheBytes: 10,
        measurable: true,
        scannedAt: DateTime.now(),
      );
      const state = StorageMaintenanceState(
        phase: StoragePhase.ready,
        selected: {
          StorageCategory.oldSessions,
          StorageCategory.runtimeLogs,
          StorageCategory.cliCaches,
        },
      );

      expect(state.copyWith(usage: usage).selectedBytes, 100);
    },
  );

  test(
    'selectedBytes adds non-candidate old logs and caches without double counting',
    () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final usage = StorageUsage(
        sessions: [
          SessionUsage(
            ref: const SessionRef(
              workspaceId: 'w1',
              sessionId: 'cand',
              title: 'Cand',
              updatedAt: 0,
              pinned: false,
              running: false,
              dir: '/root/cand',
            ),
            bytes: 100,
            logBytes: 10,
            cacheBytes: 5,
          ),
          SessionUsage(
            ref: const SessionRef(
              workspaceId: 'w1',
              sessionId: 'pinned',
              title: 'Pinned',
              updatedAt: 0,
              pinned: true,
              running: false,
              dir: '/root/pinned',
            ),
            bytes: 200,
            logBytes: 20,
            cacheBytes: 8,
          ),
          SessionUsage(
            ref: SessionRef(
              workspaceId: 'w1',
              sessionId: 'recent',
              title: 'Recent',
              updatedAt: now,
              pinned: false,
              running: false,
              dir: '/root/recent',
            ),
            bytes: 300,
            logBytes: 1000,
            cacheBytes: 500,
          ),
        ],
        totalBytes: 600,
        runtimeLogBytes: 1030,
        cliCacheBytes: 513,
        measurable: true,
        scannedAt: DateTime.now(),
      );
      const state = StorageMaintenanceState(
        phase: StoragePhase.ready,
        selected: {
          StorageCategory.oldSessions,
          StorageCategory.runtimeLogs,
          StorageCategory.cliCaches,
        },
      );

      // Candidate whole size (100) + the pinned old session's logs/caches
      // (20 + 8). The candidate's own logs are already inside its whole size
      // and the recent session is outside the window.
      expect(state.copyWith(usage: usage).selectedBytes, 128);
    },
  );

  test(
    'selectedBytes counts a candidate logs and caches when old sessions are not selected',
    () {
      final usage = StorageUsage(
        sessions: [
          SessionUsage(
            ref: const SessionRef(
              workspaceId: 'w1',
              sessionId: 'old',
              title: 'Old',
              updatedAt: 0,
              pinned: false,
              running: false,
              dir: '/root/old',
            ),
            bytes: 100,
            logBytes: 10,
            cacheBytes: 5,
          ),
        ],
        totalBytes: 100,
        runtimeLogBytes: 10,
        cliCacheBytes: 5,
        measurable: true,
        scannedAt: DateTime.now(),
      );
      const state = StorageMaintenanceState(
        phase: StoragePhase.ready,
        selected: {StorageCategory.runtimeLogs, StorageCategory.cliCaches},
      );

      expect(state.copyWith(usage: usage).selectedBytes, 15);
    },
  );

  test('refresh keeps the cursor cache and recalculate re-walks', () async {
    final store = JsonStorageScanCursorStore(
      fs: fs,
      filePath: storage.paths.storageScanCursorsJson,
    );
    final built = build(store: store);
    await built.cubit.load();
    expect(built.cubit.state.cacheHits, 0);

    await built.cubit.refresh();
    expect(built.cubit.state.cacheHits, 1);

    await built.cubit.recalculate();
    expect(built.cubit.state.cacheHits, 0);
  });

  test('ensureLoaded only runs the first scan once', () async {
    final built = build();

    await built.cubit.ensureLoaded();
    await built.cubit.ensureLoaded();

    expect(built.catalog.loads, 1);
    expect(built.cubit.state.phase, StoragePhase.ready);
  });

  test(
    'cancelScan during a scan returns to ready with the previous usage',
    () async {
      final built = build();
      await built.cubit.load();
      final usage = built.cubit.state.usage;
      expect(built.cubit.state.phase, StoragePhase.ready);

      // _scan emits `scanning` synchronously before its first await, so the
      // state is already scanning when refresh() returns the future.
      unawaited(built.cubit.refresh());
      expect(built.cubit.state.phase, StoragePhase.scanning);

      built.cubit.cancelScan();

      expect(built.cubit.state.phase, StoragePhase.ready);
      expect(built.cubit.state.usage, same(usage));

      // The stale scan result must not overwrite the cancelled state.
      await Future<void>.delayed(Duration.zero);
      expect(built.cubit.state.phase, StoragePhase.ready);
    },
  );

  test('resetSelection restores the entry-point default', () {
    final built = build();
    built.cubit.seed(
      const StorageMaintenanceState(
        phase: StoragePhase.ready,
        selected: {
          StorageCategory.oldSessions,
          StorageCategory.runtimeLogs,
          StorageCategory.cliCaches,
        },
      ),
    );

    built.cubit.resetSelection();

    expect(
      built.cubit.state.selected,
      StorageMaintenanceCubit.defaultSelection,
    );
    expect(
      built.cubit.state.selected.contains(StorageCategory.oldSessions),
      isFalse,
    );
  });

  test('resetSelection is a no-op while cleaning', () {
    final built = build();
    const seeded = {StorageCategory.oldSessions, StorageCategory.runtimeLogs};
    built.cubit.seed(
      const StorageMaintenanceState(
        phase: StoragePhase.cleaning,
        selected: seeded,
      ),
    );

    built.cubit.resetSelection();

    expect(built.cubit.state.phase, StoragePhase.cleaning);
    expect(built.cubit.state.selected, seeded);
  });
}
