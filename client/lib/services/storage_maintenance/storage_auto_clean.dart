import '../../utils/logging/logger.dart';
import '../storage/home_storage.dart';
import 'session_catalog_port.dart';
import 'storage_cleanup_service.dart';
import 'storage_maintenance_settings_store.dart';
import 'storage_path_rules.dart';
import 'storage_scan_service.dart';
import 'storage_usage_models.dart';

/// How often the opt-in auto-clean may run.
const Duration storageAutoCleanInterval = Duration(days: 7);

/// Runs the disposable-only cleanup when the user enabled it and the interval
/// has elapsed. Never deletes a session.
Future<CleanupReport?> runScheduledStorageCleanup({
  required HomeStorage storage,
  required SessionCatalogPort catalog,
  required bool Function(String sessionId) isBusy,
  required StoragePathRules rules,
  DateTime Function() now = DateTime.now,
}) async {
  final store = StorageMaintenanceSettingsStore(storage: storage);
  final settings = await store.load();
  if (!settings.autoEnabled) return null;
  final nowMs = now().millisecondsSinceEpoch;
  if (settings.lastRunAt != 0 &&
      nowMs - settings.lastRunAt < storageAutoCleanInterval.inMilliseconds) {
    return null;
  }
  try {
    final sessions = await StorageScanService(
      storage: storage,
      catalog: catalog,
      isBusy: isBusy,
      rules: rules,
    ).listSessions();
    final report =
        await StorageCleanupService(
          storage: storage,
          catalog: catalog,
          isBusy: isBusy,
          rules: rules,
        ).clearDisposable(
          categories: const {
            StorageCategory.runtimeLogs,
            StorageCategory.cliCaches,
          },
          sessions: sessions,
        );
    await store.save(settings.copyWith(lastRunAt: nowMs));
    appLogger.i(
      '[storage-cleanup] auto released=${report.releasedBytes}B '
      'paths=${report.deletedPaths} skipped=${report.skippedBusy} '
      'failed=${report.failures.length}',
    );
    return report;
  } on Object catch (error, stackTrace) {
    appLogger.e(
      '[storage-cleanup] auto failed',
      error: error,
      stackTrace: stackTrace,
    );
    return null;
  }
}
