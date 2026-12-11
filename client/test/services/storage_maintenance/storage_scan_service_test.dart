import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';
import 'package:teampilot/services/storage_maintenance/storage_scan_service.dart';
import 'package:teampilot/services/storage_maintenance/storage_usage_models.dart';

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
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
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
      rules: const StoragePathRules(toolIds: _toolIds),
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
      rules: const StoragePathRules(toolIds: _toolIds),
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
      rules: const StoragePathRules(toolIds: _toolIds),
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
      rules: const StoragePathRules(toolIds: _toolIds),
    );
    final progress = <int>[];

    await service.scan(onProgress: (p) => progress.add(p.done));

    expect(progress.last, 2);
  });

  test(
    'emits enumerating per workspace then measuring from done == 1',
    () async {
      final catalog = _FakeCatalog({
        'w1': [_appSession(id: 's1', workspaceId: 'w1')],
        'w2': [_appSession(id: 's2', workspaceId: 'w2')],
      });
      final service = StorageScanService(
        storage: storage,
        catalog: catalog,
        isBusy: (_) => false,
        rules: const StoragePathRules(toolIds: _toolIds),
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
      expect(measuring.first.done, 1);
      expect(measuring.last.done, 2);
    },
  );
}
