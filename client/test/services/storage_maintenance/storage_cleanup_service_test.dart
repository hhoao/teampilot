import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/directory_sizer.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_cleanup_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';

import '../../support/in_memory_filesystem.dart';

const _toolIds = {
  'codex',
  'opencode',
  'cursor',
  'qoder-cn',
  'claude',
  'codebuddy',
};

class _FakeCatalog implements SessionCatalogPort {
  _FakeCatalog(this.byWorkspace);

  final Map<String, List<AppSession>> byWorkspace;
  final List<String> deleted = [];
  final Set<String> failOn = {};

  @override
  Future<List<Workspace>> loadWorkspaces() async => const [];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      byWorkspace[workspaceId] ?? const [];

  @override
  Future<void> deleteSession(String sessionId) async {
    if (failOn.contains(sessionId)) throw StateError('boom');
    deleted.add(sessionId);
  }
}

const root = '/root';
const sessionDir = '$root/workspace/workspaces/w1/sessions/s1';

class _FaultyFilesystem extends InMemoryFilesystem {
  _FaultyFilesystem({this.failOn});

  final String? failOn;
  int removals = 0;

  @override
  Future<void> removeRecursive(String path) async {
    if (path == failOn) throw StateError('cannot remove $path');
    removals++;
    return super.removeRecursive(path);
  }
}

class _RemoteFilesystem extends InMemoryFilesystem {
  @override
  bool get isRemote => true;
}

class _NoMeasureSizer extends DirectorySizer {
  const _NoMeasureSizer();

  @override
  Future<TreeMeasure> measure(
    Filesystem fs,
    String root, {
    bool Function()? isCancelled,
    void Function(TreeMeasure progress)? onProgress,
    void Function(String relativePath, int bytes)? onFile,
  }) async {
    throw StateError('must not measure on a remote plane');
  }
}

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString('$sessionDir/runtime/codex/logs/a.log', 'aaaa');
    await fs.writeString('$sessionDir/runtime/codex/traces/t.json', 'bb');
    await fs.writeString('$sessionDir/runtime/codex/cache/c.bin', 'ccc');
    await fs.writeString(
      '$sessionDir/runtime/codex/plugins/cache/p.pptx',
      'dddd',
    );
    await fs.writeString(
      '$sessionDir/runtime/codex/skills/s/logs/keep.txt',
      'e',
    );
    await fs.writeString('$sessionDir/runtime/codex/state.sqlite', 'ff');
    await fs.writeString('$sessionDir/rewind/objects/pack/p', 'ggg');
    await fs.writeString('$sessionDir/session.json', '{}');
  });

  SessionRef ref({bool running = false, bool pinned = false}) => SessionRef(
    workspaceId: 'w1',
    sessionId: 's1',
    title: 'S1',
    updatedAt: 0,
    pinned: pinned,
    running: running,
    dir: sessionDir,
  );

  test('clears only whitelisted log paths and keeps skill assets', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
    );

    expect(report.releasedBytes, 4 + 2);
    expect((await fs.stat('$sessionDir/runtime/codex/logs')).exists, isFalse);
    expect((await fs.stat('$sessionDir/runtime/codex/traces')).exists, isFalse);
    expect(
      (await fs.stat(
        '$sessionDir/runtime/codex/skills/s/logs/keep.txt',
      )).exists,
      isTrue,
    );
    expect(
      (await fs.stat('$sessionDir/runtime/codex/cache/c.bin')).exists,
      isTrue,
    );
    expect((await fs.stat('$sessionDir/session.json')).exists, isTrue);
    expect((await fs.stat('$sessionDir/rewind/objects/pack/p')).exists, isTrue);
  });

  test(
    'clears cache copies but keeps the plugins cache target when linked',
    () async {
      await fs.ensureDir('$root/shared/plugins/cache');
      await fs.writeString('$root/shared/plugins/cache/keep.pptx', 'zzzz');
      await fs.createSymlink(
        target: '$root/shared/plugins/cache',
        linkPath: '$sessionDir/runtime/opencode/cache',
      );
      final service = StorageCleanupService(
        storage: storage,
        catalog: _FakeCatalog(const {}),
        isBusy: (_) => false,
        rules: const StoragePathRules(toolIds: _toolIds),
      );

      await service.clearDisposable(
        categories: const {StorageCategory.cliCaches},
        sessions: [ref()],
      );

      expect(
        (await fs.stat('$sessionDir/runtime/codex/cache/c.bin')).exists,
        isFalse,
      );
      expect(
        (await fs.stat(
          '$sessionDir/runtime/codex/plugins/cache/p.pptx',
        )).exists,
        isFalse,
      );
      expect(
        (await fs.stat('$root/shared/plugins/cache/keep.pptx')).exists,
        isTrue,
      );
    },
  );

  test('skips running sessions', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (id) => id == 's1',
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref(running: true)],
    );

    expect(report.skippedBusy, 1);
    expect(report.releasedBytes, 0);
    expect((await fs.stat('$sessionDir/runtime/codex/logs')).exists, isTrue);
  });

  test(
    'deletes sessions through the catalog and aggregates failures',
    () async {
      final catalog = _FakeCatalog(const {})..failOn.add('s2');
      final service = StorageCleanupService(
        storage: storage,
        catalog: catalog,
        isBusy: (_) => false,
        rules: const StoragePathRules(toolIds: _toolIds),
      );
      final candidates = [
        SessionUsage(ref: ref(), bytes: 100, logBytes: 6, cacheBytes: 7),
        SessionUsage(
          ref: SessionRef(
            workspaceId: 'w1',
            sessionId: 's2',
            title: 'S2',
            updatedAt: 0,
            pinned: false,
            running: false,
            dir: '$root/workspace/workspaces/w1/sessions/s2',
          ),
          bytes: 50,
          logBytes: 0,
          cacheBytes: 0,
        ),
      ];

      final report = await service.deleteSessions(candidates);

      expect(catalog.deleted, ['s1']);
      expect(report.deletedSessions, 1);
      expect(report.releasedBytes, 100);
      expect(report.failures.single.path, contains('s2'));
    },
  );

  test('stops when cancelled', () async {
    final service = StorageCleanupService(
      storage: storage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
      isCancelled: () => true,
    );

    expect(report.releasedBytes, 0);
    expect((await fs.stat('$sessionDir/runtime/codex/logs')).exists, isTrue);
  });

  test(
    'deleteSessions skips a busy candidate without touching the catalog',
    () async {
      final catalog = _FakeCatalog(const {});
      final service = StorageCleanupService(
        storage: storage,
        catalog: catalog,
        isBusy: (id) => id == 's1',
        rules: const StoragePathRules(toolIds: _toolIds),
      );
      final candidates = [
        SessionUsage(ref: ref(), bytes: 100, logBytes: 6, cacheBytes: 7),
      ];

      final report = await service.deleteSessions(candidates);

      expect(catalog.deleted, isEmpty);
      expect(report.deletedSessions, 0);
      expect(report.releasedBytes, 0);
      expect(report.skippedBusy, 1);
    },
  );

  test('clearDisposable keeps going after one target fails', () async {
    final faulty = _FaultyFilesystem(failOn: '$sessionDir/runtime/codex/logs');
    final faultyStorage = HomeStorage.forTesting(
      filesystem: faulty,
      paths: const AppPaths(root),
    );
    await faulty.writeString('$sessionDir/runtime/codex/logs/a.log', 'aaaa');
    await faulty.writeString('$sessionDir/runtime/codex/traces/t.json', 'bb');
    final service = StorageCleanupService(
      storage: faultyStorage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
    );

    expect(report.failures, hasLength(1));
    expect(report.failures.single.path, '$sessionDir/runtime/codex/logs');
    expect(
      (await faulty.stat('$sessionDir/runtime/codex/logs/a.log')).exists,
      isTrue,
    );
    expect(
      (await faulty.stat('$sessionDir/runtime/codex/traces/t.json')).exists,
      isFalse,
    );
  });

  test('cancellation stops before the second target', () async {
    final faulty = _FaultyFilesystem();
    final faultyStorage = HomeStorage.forTesting(
      filesystem: faulty,
      paths: const AppPaths(root),
    );
    await faulty.writeString('$sessionDir/runtime/codex/logs/a.log', 'aaaa');
    await faulty.writeString('$sessionDir/runtime/codex/traces/t.json', 'bb');
    final service = StorageCleanupService(
      storage: faultyStorage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
      isCancelled: () => faulty.removals >= 1,
    );

    expect(report.deletedPaths, 1);
    final logsGone = !(await faulty.stat(
      '$sessionDir/runtime/codex/logs',
    )).exists;
    final tracesGone = !(await faulty.stat(
      '$sessionDir/runtime/codex/traces',
    )).exists;
    expect(logsGone ^ tracesGone, isTrue);
  });

  test('remote planes clear targets without measuring bytes', () async {
    final remoteFs = _RemoteFilesystem();
    await remoteFs.writeString('$sessionDir/runtime/codex/logs/a.log', 'aaaa');
    final remoteStorage = HomeStorage.forTesting(
      filesystem: remoteFs,
      paths: const AppPaths(root),
    );
    final service = StorageCleanupService(
      storage: remoteStorage,
      catalog: _FakeCatalog(const {}),
      isBusy: (_) => false,
      sizer: const _NoMeasureSizer(),
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    final report = await service.clearDisposable(
      categories: const {StorageCategory.runtimeLogs},
      sessions: [ref()],
    );

    expect(report.deletedPaths, 1);
    expect(report.releasedBytes, 0);
    expect(report.failures, isEmpty);
    expect(
      (await remoteFs.stat('$sessionDir/runtime/codex/logs')).exists,
      isFalse,
    );
  });
}
