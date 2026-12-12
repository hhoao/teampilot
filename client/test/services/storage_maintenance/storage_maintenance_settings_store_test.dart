import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage_maintenance/storage_maintenance_settings_store.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  late InMemoryFilesystem fs;
  late HomeStorage storage;

  setUp(() {
    fs = InMemoryFilesystem();
    storage = HomeStorage.forTesting(
      filesystem: fs,
      paths: const AppPaths('/root'),
    );
  });

  test('defaults to off with a 30 day cutoff', () async {
    final settings = await StorageMaintenanceSettingsStore(
      storage: storage,
    ).load();

    expect(settings.autoEnabled, isFalse);
    expect(settings.cutoffDays, 30);
    expect(settings.lastRunAt, 0);
  });

  test('round-trips through the home plane', () async {
    final store = StorageMaintenanceSettingsStore(storage: storage);
    await store.save(
      const StorageMaintenanceSettings(
        autoEnabled: true,
        lastRunAt: 42,
        cutoffDays: 90,
      ),
    );

    final loaded = await store.load();

    expect(loaded.autoEnabled, isTrue);
    expect(loaded.lastRunAt, 42);
    expect(loaded.cutoffDays, 90);
    expect((await fs.stat('/root/ui/storage-maintenance.json')).exists, isTrue);
  });

  test('corrupt json falls back to defaults', () async {
    await fs.writeString('/root/ui/storage-maintenance.json', 'not json');

    final loaded = await StorageMaintenanceSettingsStore(
      storage: storage,
    ).load();

    expect(loaded.autoEnabled, isFalse);
    expect(loaded.cutoffDays, 30);
  });
}
