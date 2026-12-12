import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../cubits/notification_cubit.dart';
import '../../cubits/progress_activity_cubit.dart';
import '../../cubits/session_usage_cubit.dart';
import '../../models/session_usage_dashboard.dart';
import '../../models/cursor_usage_range.dart';
import '../../repositories/launch_profile_repository.dart';
import '../../repositories/session_repository.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../../services/cursor_usage/cursor_usage_api_client.dart';
import '../../services/cursor_usage/cursor_usage_event_source.dart';
import '../../services/notification/notification_recorder.dart';
import '../../services/storage/home_storage.dart';
import '../../services/usage/cursor_usage_sync_adapter.dart';
import '../../services/usage/usage_data_worker.dart';
import '../../utils/retryable_memo.dart';
import '../session_usage_services.dart';
import 'cursor_usage_stack.dart';

/// Session usage aggregation plus the notification and progress-activity
/// cubits that the shell boots alongside it.
typedef SessionUsageWiring = ({
  CursorUsageApiClient cursorUsageApiClient,
  SessionUsageCubit sessionUsageCubit,
  Future<void> Function() warmStartupCaches,
  NotificationCubit notificationCubit,
  Future<void> Function() notificationBootstrap,
  ProgressActivityCubit progressActivityCubit,
});

/// Builds the session usage and notification objects bound to one home plane.
///
/// The Cursor stack inside is rebuilt on every home-plane change, so the
/// returned `warmStartupCaches` keeps tracking the active plane.
SessionUsageWiring wireSessionUsage({
  required HomeStorage storage,
  required AgentCapabilityCatalog registry,
  required SessionRepository sessions,
  required LaunchProfileRepository teams,
}) {
  final cursorUsageApiClient = CursorUsageApiClient();
  // The Cursor stack resolves paths and the filesystem from the active home
  // plane, so it is rebuilt whenever that plane changes instead of pinning
  // the first one for the whole app lifetime.
  var cursorStackGeneration = -1;
  CursorUsageStack? cachedCursorStack;
  CursorUsageStack cursorStack() {
    if (cachedCursorStack == null ||
        cursorStackGeneration != storage.generation) {
      cursorStackGeneration = storage.generation;
      cachedCursorStack = CursorUsageStack(
        storage: storage,
        api: cursorUsageApiClient,
      );
    }
    return cachedCursorStack!;
  }

  final cursorAdapter = CursorUsageSyncAdapter(
    listAccounts: () => cursorStack().registry.list(),
    loadAccount: (accountId, range, mode) => cursorStack().coordinator.load(
      accountId: accountId,
      range: range,
      mode: mode,
    ),
  );
  final accountUsage = CallbackSessionUsageAccountCapability(
    agentId: const AgentId('cursor'),
    listAccounts: () async => [
      for (final account in await cursorStack().registry.list())
        SessionUsageAccount(
          id: account.accountId,
          displayName: account.providerName ?? account.label,
          enabled: account.enabled,
        ),
    ],
    refreshAccounts: (window, full) => cursorAdapter.syncFor(
      switch (window.preset) {
        SessionUsageRangePreset.today => UsageRange.today,
        SessionUsageRangePreset.last24Hours => UsageRange.last24Hours,
        SessionUsageRangePreset.sevenDays => UsageRange.sevenDays,
        SessionUsageRangePreset.fourteenDays => UsageRange.fourteenDays,
        SessionUsageRangePreset.thirtyDays => UsageRange.thirtyDays,
        SessionUsageRangePreset.all => UsageRange.all,
        SessionUsageRangePreset.custom => UsageRange.custom,
      },
      window.startMs,
      window.endMs,
      full: full,
    ),
  );

  // One resident worker serves both dashboard aggregation and the local
  // store's upsert planning, so neither re-reads the multi-MB store on the UI
  // isolate. The cubit owns its lifetime and closes it on dispose.
  final usageWorker = IsolateUsageDataWorker();
  final sessionUsageServices = SessionUsageServices.forStorage(
    storage: storage,
    registry: registry,
    sessions: sessions,
    teams: teams,
    storeWorker: usageWorker,
    loadCursorAccountUsage: () => CursorUsageEventSource(
      cli: const AgentId('cursor'),
      listAccounts: () => cursorStack().registry.list(),
      loadCache: (accountId) => cursorStack().cacheStore.load(accountId),
    ).loadEvents(),
  );
  final sessionUsageCubit = SessionUsageCubit(
    loadUsageSource: sessionUsageServices.loadUsageSource,
    loadLastSyncAtMs: sessionUsageServices.loadLastSyncAtMs,
    accountUsage: accountUsage,
    worker: usageWorker,
    syncAll: sessionUsageServices.syncAll,
    startSync: sessionUsageServices.startSync,
    startFullSync: sessionUsageServices.startFullSync,
    loadPricing: sessionUsageServices.loadPricing,
    savePricing: sessionUsageServices.savePricing,
    loadUsageStats: sessionUsageServices.loadUsageStats,
    compactUsage: sessionUsageServices.compactUsage,
    loadSessions: sessionUsageServices.loadSessions,
    loadTeams: sessionUsageServices.loadTeams,
    storageChanges: storage.changes.map<void>((_) {}),
  );
  // Usage events are loaded on demand by the usage page. Loading them here
  // would pull the whole event store through the home plane before the
  // first frame — tens of MB over SSH, decrypted on the UI isolate.
  Future<void> warmStartupCaches() => warmCursorUsage(
    accounts: () => cursorStack().registry.list(),
    load: (accountId) => cursorStack().coordinator.load(
      accountId: accountId,
      range: const CursorUsagePresetRange(CursorUsagePreset.billingCycle),
    ),
  );

  final notificationCubit = NotificationCubit(storage: storage);
  // Lazy: the first read is home-plane I/O, so the unreachable splash must
  // not start it. Success is memoized; a transient failure is not, so the
  // next hot-recovery attempt retries instead of reusing a rejected future.
  final notificationBootstrap = retryableMemo(notificationCubit.load);
  NotificationRecorder.install(notificationCubit);
  final progressActivityCubit = ProgressActivityCubit(
    historyRecorder: notificationCubit,
  );

  return (
    cursorUsageApiClient: cursorUsageApiClient,
    sessionUsageCubit: sessionUsageCubit,
    warmStartupCaches: warmStartupCaches,
    notificationCubit: notificationCubit,
    notificationBootstrap: notificationBootstrap,
    progressActivityCubit: progressActivityCubit,
  );
}
