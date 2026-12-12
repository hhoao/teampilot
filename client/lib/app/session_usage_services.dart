import 'dart:async';
import 'dart:typed_data';

import '../models/app_session.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../models/session_usage_pricing.dart';
import '../models/session_usage_sync_state.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../repositories/launch_profile_repository.dart';
import '../repositories/session_repository.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../services/io/local_filesystem.dart';
import '../services/storage/home_storage.dart';
import '../services/usage/json_usage_cursor_store.dart';
import '../services/usage/json_usage_pricing_store.dart';
import '../services/usage/json_usage_store.dart';
import '../services/usage/json_usage_sync_state_store.dart';
import '../services/usage/session_usage_sync_service.dart';
import '../services/chat/conversation/history/session_history_context_builder.dart';
import '../services/usage/team_pilot_usage_scan_target_provider.dart';
import '../services/usage/usage_data_worker.dart';
import '../services/usage/usage_pricing_store.dart';
import '../services/usage/usage_store.dart';
import '../services/usage/usage_sync_control.dart';

/// App-level wiring for agent CLI usage tracking.
///
/// Stores are reused for the current home plane; `JsonUsageStore` detects
/// external file changes by fingerprint. A home-plane swap rebuilds this
/// object. The page owns foreground scheduling; this object builds sync
/// handles and storage-maintenance operations.
final class SessionUsageServices {
  SessionUsageServices._({
    required this.syncAll,
    required this.startSync,
    required this.startFullSync,
    required this.loadUsageSource,
    required this.loadLastSyncAtMs,
    required this.loadPricing,
    required this.savePricing,
    required this.loadUsageStats,
    required this.compactUsage,
    required this.loadSessions,
    required this.loadTeams,
  });

  final Future<UsageSyncResult> Function() syncAll;
  final UsageSyncHandle Function() startSync;
  final UsageSyncHandle Function() startFullSync;
  final Future<UsageSource> Function() loadUsageSource;
  final Future<int?> Function() loadLastSyncAtMs;
  final Future<UsagePricingLoad> Function() loadPricing;
  final Future<void> Function(List<UsagePriceRule> rules) savePricing;
  final Future<UsageStoreStats> Function() loadUsageStats;
  final Future<UsageCompactResult> Function({int? retainAfterMs}) compactUsage;
  final Future<List<AppSession>> Function() loadSessions;
  final Future<List<TeamProfile>> Function() loadTeams;

  factory SessionUsageServices.forStorage({
    required HomeStorage storage,
    required AgentCapabilityCatalog registry,
    SessionRepository? sessions,
    LaunchProfileRepository? teams,
    Future<List<AppSession>> Function()? loadSessions,
    Future<List<TeamProfile>> Function()? loadTeams,
    Future<List<SessionUsageEvent>> Function()? loadCursorAccountUsage,
    UsageStoreWorker? storeWorker,
  }) {
    final registryForPlane = registry;

    // Default loaders construct a repository per call so they follow the
    // current plane; injected loaders take precedence.
    Future<List<AppSession>> defaultLoadSessions() =>
        (sessions ??
                SessionRepository(storage: storage, registry: registryForPlane))
            .loadSessions();
    Future<List<TeamProfile>> defaultLoadTeams() =>
        (teams ?? LaunchProfileRepository(storage: storage)).loadTeamProfiles();
    final loadSessionsFn = loadSessions ?? defaultLoadSessions;
    final loadTeamsFn = loadTeams ?? defaultLoadTeams;

    const syncOverlapMs = 15 * 60 * 1000;

    String? planeKey;
    _PlaneUsageStores? planeStores;

    _PlaneUsageStores currentStores() {
      final key = '${storage.generation}:${storage.paths.usageEventsFile}';
      if (planeStores == null || planeKey != key) {
        planeKey = key;
        planeStores = _PlaneUsageStores(storage, storeWorker);
      }
      return planeStores!;
    }

    SessionUsageSyncService newSync(
      _PlaneUsageStores stores, {
      required bool scanAll,
      required int? sinceMs,
    }) => SessionUsageSyncService(
      targets: TeamPilotUsageScanTargetProvider(
        storage: storage,
        builder: SessionHistoryContextBuilder(registry: registryForPlane),
        loadSessions: loadSessionsFn,
        loadTeams: loadTeamsFn,
        scanAll: scanAll,
        sinceMs: sinceMs,
      ),
      store: stores.store,
      cursors: stores.cursors,
      registry: registryForPlane,
    );

    Future<void> noteSync(
      _PlaneUsageStores stores,
      UsageSyncResult result, {
      required bool wasFullScan,
      required UsageSyncState previous,
    }) async {
      if (result.cancelled) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      await stores.syncState.save(
        UsageSyncState(
          lastFullScanAtMs: wasFullScan && result.errors.isEmpty
              ? now
              : previous.lastFullScanAtMs,
          lastSyncAtMs: now,
        ),
      );
    }

    Future<void> maybeCompact(
      _PlaneUsageStores stores, {
      required bool changed,
    }) async {
      // A sync that appended nothing cannot make the store more compact.
      if (!changed) return;
      try {
        await stores.store.maybeCompact();
      } on Object {
        // Maintenance is best-effort; the sync result remains authoritative.
      }
    }

    Future<UsageSyncResult> runSync({
      required bool full,
      UsageSyncControl? control,
      void Function(UsageSyncProgress)? onProgress,
    }) async {
      final stores = currentStores();
      final previous = await stores.syncState.load();
      final wasFullScan = full || !previous.hasBaseline;
      final sinceMs = previous.lastSyncAtMs == null
          ? null
          : previous.lastSyncAtMs! - syncOverlapMs;
      final result = await newSync(
        stores,
        scanAll: wasFullScan,
        sinceMs: sinceMs,
      ).syncAll(control: control, onProgress: onProgress);
      await noteSync(
        stores,
        result,
        wasFullScan: wasFullScan,
        previous: previous,
      );
      await maybeCompact(
        stores,
        changed: result.inserted > 0 || result.updated > 0,
      );
      return result;
    }

    UsageSyncHandle startHandle({required bool full}) {
      final control = UsageSyncControl();
      final progress = StreamController<UsageSyncProgress>.broadcast(
        sync: true,
      );
      final done = Future.microtask(
        () => runSync(full: full, control: control, onProgress: progress.add),
      ).whenComplete(progress.close);
      return UsageSyncHandle(
        done: done,
        progress: progress.stream,
        cancel: control.cancel,
      );
    }

    UsageSyncHandle startSync() => startHandle(full: false);

    UsageSyncHandle startFullSync() => startHandle(full: true);

    Future<UsageSyncResult> syncAll() => runSync(full: false);

    Future<UsageSource> loadUsageSource() async {
      // Account rows replace the legacy CSV import: keeping both would double
      // count, since the two id schemes cannot be reconciled.
      final imported =
          await (loadCursorAccountUsage?.call() ??
              Future<List<SessionUsageEvent>>.value(const []));
      final path = storage.paths.usageEventsFile;
      if (storage.fs is LocalFilesystem) {
        // The resident worker opens a local store itself, so the UI isolate
        // never copies the multi-MB JSONL just to hand it across.
        return UsageSource.localFile(localPath: path, cursorEvents: imported);
      }
      final bytes = await storage.fs.readBytes(path);
      return UsageSource(
        eventsJsonl: bytes is Uint8List
            ? bytes
            : Uint8List.fromList(bytes ?? const <int>[]),
        cursorEvents: imported,
      );
    }

    Future<int?> loadLastSyncAtMs() async =>
        (await currentStores().syncState.load()).lastSyncAtMs;

    return SessionUsageServices._(
      syncAll: syncAll,
      startSync: startSync,
      startFullSync: startFullSync,
      loadUsageSource: loadUsageSource,
      loadLastSyncAtMs: loadLastSyncAtMs,
      loadPricing: () => currentStores().pricing.load(),
      savePricing: (rules) => currentStores().pricing.save(rules),
      loadUsageStats: () => currentStores().store.stats(),
      compactUsage: ({int? retainAfterMs}) =>
          currentStores().store.compact(retainAfterMs: retainAfterMs),
      loadSessions: loadSessionsFn,
      loadTeams: loadTeamsFn,
    );
  }
}

final class _PlaneUsageStores {
  _PlaneUsageStores(HomeStorage storage, UsageStoreWorker? worker)
    : store = JsonUsageStore(
        fs: storage.fs,
        filePath: storage.paths.usageEventsFile,
        // Only a local store can be opened by the worker's own isolate.
        worker: storage.fs is LocalFilesystem ? worker : null,
      ),
      cursors = JsonUsageCursorStore(
        fs: storage.fs,
        filePath: storage.paths.usageCursorsFile,
      ),
      pricing = JsonUsagePricingStore(
        fs: storage.fs,
        filePath: storage.paths.usagePricingFile,
      ),
      syncState = JsonUsageSyncStateStore(
        fs: storage.fs,
        filePath: storage.paths.usageSyncStateFile,
      );

  final JsonUsageStore store;
  final JsonUsageCursorStore cursors;
  final JsonUsagePricingStore pricing;
  final JsonUsageSyncStateStore syncState;
}
