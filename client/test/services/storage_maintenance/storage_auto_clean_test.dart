import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/session_catalog_port.dart';
import 'package:teampilot/services/storage_maintenance/storage_auto_clean.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';
import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';

import '../../support/in_memory_filesystem.dart';

const _toolIds = {
  'codex',
  'opencode',
  'cursor',
  'qoder-cn',
  'claude',
  'codebuddy',
};

class _Catalog implements SessionCatalogPort {
  @override
  Future<List<Workspace>> loadWorkspaces() async => [
    Workspace(workspaceId: 'w1', display: 'w1', createdAt: 0),
  ];

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async =>
      [
        AppSession(
          sessionId: 's1',
          workspaceId: workspaceId,
          display: 'S1',
          createdAt: 1,
          updatedAt: 1,
        ),
      ];

  @override
  Future<void> deleteSession(String sessionId) async {}
}

const root = '/root';
const logPath =
    '$root/workspace/workspaces/w1/sessions/s1/runtime/codex/logs/a.log';

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() async {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths(root),
    );
    await fs.writeString(logPath, 'aaaa');
  });

  test('does nothing while disabled', () async {
    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    expect(report, isNull);
    expect((await fs.stat(logPath)).exists, isTrue);
  });

  test('clears disposable state and records the run time', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(const StorageMaintenanceSettings(autoEnabled: true));
    final now = DateTime.utc(2026, 12, 11);

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
      now: () => now,
    );

    expect(report, isNotNull);
    expect(report!.releasedBytes, 4);
    expect((await fs.stat(logPath)).exists, isFalse);
    final saved = await store.load();
    expect(saved.lastRunAt, now.millisecondsSinceEpoch);
    expect(saved.autoEnabled, isTrue);
  });

  test('skips while the interval has not elapsed', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    final now = DateTime.utc(2026, 12, 11);
    await store.save(
      StorageMaintenanceSettings(
        autoEnabled: true,
        lastRunAt: now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
      ),
    );

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
      now: () => now,
    );

    expect(report, isNull);
    expect((await fs.stat(logPath)).exists, isTrue);
  });

  test('never deletes sessions', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(const StorageMaintenanceSettings(autoEnabled: true));

    final report = await runScheduledStorageCleanup(
      storage: storage,
      catalog: _Catalog(),
      isBusy: (_) => false,
      rules: const StoragePathRules(toolIds: _toolIds),
    );

    expect(report!.deletedSessions, 0);
    expect(
      (await fs.stat('$root/workspace/workspaces/w1/sessions/s1')).exists,
      isTrue,
    );
  });
}
