import 'package:teampilot_common/agent_id.dart';
import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../models/app_session.dart';
import '../models/session_usage_dashboard.dart';
import '../models/session_usage_pricing.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../services/usage/session_usage_sync_service.dart';
import '../services/usage/usage_dashboard_engine.dart';
import '../services/usage/usage_data_worker.dart';
import '../services/usage/usage_pricing_store.dart';
import '../services/usage/usage_store.dart';
import '../services/usage/usage_sync_control.dart';
import '../utils/logging/logger.dart';

enum SessionUsageStatus { initial, loading, ready, error }

final class SessionUsageState extends Equatable {
  SessionUsageState({
    this.status = SessionUsageStatus.initial,
    this.dashboard = const UsageDashboard(),
    this.range = UsageRange.all,
    this.customStartMs,
    this.customEndMs,
    this.liveEnd = false,
    this.cli,
    this.groupBy = UsageGroupBy.session,
    this.query = '',
    this.isSyncing = false,
    this.isComputing = false,
    this.lastSyncAtMs,
    this.lastSyncResult,
    List<UsageSyncError> syncErrors = const [],
    this.syncFailed = false,
    this.syncProgress,
    this.isCancelling = false,
    this.syncCancelled = false,
    this.lastSyncManual = true,
    this.pricing = const UsagePricingCatalog(),
    this.pricingSaving = false,
    this.pricingCorrupted = false,
    this.pricingError,
    this.usageStats,
    this.maintenanceBusy = false,
    this.maintenanceError,
    this.errorMessage,
    this.accountId,
    List<SessionUsageAccount> accounts = const [],
  }) : syncErrors = List.unmodifiable(syncErrors),
       accounts = List.unmodifiable(accounts);

  final SessionUsageStatus status;
  final UsageDashboard dashboard;
  final UsageRange range;
  final int? customStartMs;
  final int? customEndMs;
  final bool liveEnd;
  final AgentId? cli;
  final UsageGroupBy groupBy;
  final String query;
  final bool isSyncing;
  final bool isComputing;
  final int? lastSyncAtMs;
  final UsageSyncResult? lastSyncResult;
  final List<UsageSyncError> syncErrors;
  final bool syncFailed;
  final UsageSyncProgress? syncProgress;
  final bool isCancelling;
  final bool syncCancelled;
  final bool lastSyncManual;
  final UsagePricingCatalog pricing;
  final bool pricingSaving;
  final bool pricingCorrupted;
  final String? pricingError;
  final UsageStoreStats? usageStats;
  final bool maintenanceBusy;
  final String? maintenanceError;
  final String? errorMessage;

  /// Account filter; null means every account combined.
  final String? accountId;

  /// Accounts exposed by the active account-level usage capability.
  final List<SessionUsageAccount> accounts;

  bool get hasData => dashboard.totalEventCount > 0;
  bool get hasSyncProblem => syncErrors.isNotEmpty || syncFailed;

  SessionUsageState copyWith({
    SessionUsageStatus? status,
    UsageDashboard? dashboard,
    UsageRange? range,
    int? customStartMs,
    int? customEndMs,
    bool clearCustomRange = false,
    bool? liveEnd,
    AgentId? cli,
    bool clearCli = false,
    UsageGroupBy? groupBy,
    String? query,
    bool? isSyncing,
    bool? isComputing,
    int? lastSyncAtMs,
    UsageSyncResult? lastSyncResult,
    bool clearLastSyncResult = false,
    List<UsageSyncError>? syncErrors,
    bool? syncFailed,
    UsageSyncProgress? syncProgress,
    bool clearSyncProgress = false,
    bool? isCancelling,
    bool? syncCancelled,
    bool? lastSyncManual,
    UsagePricingCatalog? pricing,
    bool? pricingSaving,
    bool? pricingCorrupted,
    String? pricingError,
    bool clearPricingError = false,
    UsageStoreStats? usageStats,
    bool? maintenanceBusy,
    String? maintenanceError,
    bool clearMaintenanceError = false,
    String? errorMessage,
    bool clearError = false,
    String? accountId,
    bool clearAccount = false,
    List<SessionUsageAccount>? accounts,
  }) {
    return SessionUsageState(
      status: status ?? this.status,
      dashboard: dashboard ?? this.dashboard,
      range: range ?? this.range,
      customStartMs: clearCustomRange
          ? null
          : (customStartMs ?? this.customStartMs),
      customEndMs: clearCustomRange ? null : (customEndMs ?? this.customEndMs),
      liveEnd: liveEnd ?? this.liveEnd,
      cli: clearCli ? null : (cli ?? this.cli),
      groupBy: groupBy ?? this.groupBy,
      query: query ?? this.query,
      isSyncing: isSyncing ?? this.isSyncing,
      isComputing: isComputing ?? this.isComputing,
      lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
      lastSyncResult: clearLastSyncResult
          ? null
          : (lastSyncResult ?? this.lastSyncResult),
      syncErrors: syncErrors ?? this.syncErrors,
      syncFailed: syncFailed ?? this.syncFailed,
      syncProgress: clearSyncProgress
          ? null
          : (syncProgress ?? this.syncProgress),
      isCancelling: isCancelling ?? this.isCancelling,
      syncCancelled: syncCancelled ?? this.syncCancelled,
      lastSyncManual: lastSyncManual ?? this.lastSyncManual,
      pricing: pricing ?? this.pricing,
      pricingSaving: pricingSaving ?? this.pricingSaving,
      pricingCorrupted: pricingCorrupted ?? this.pricingCorrupted,
      pricingError: clearPricingError
          ? null
          : (pricingError ?? this.pricingError),
      usageStats: usageStats ?? this.usageStats,
      maintenanceBusy: maintenanceBusy ?? this.maintenanceBusy,
      maintenanceError: clearMaintenanceError
          ? null
          : (maintenanceError ?? this.maintenanceError),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      accountId: clearAccount ? null : (accountId ?? this.accountId),
      accounts: accounts ?? this.accounts,
    );
  }

  @override
  List<Object?> get props => [
    status,
    dashboard,
    range,
    customStartMs,
    customEndMs,
    liveEnd,
    cli,
    groupBy,
    query,
    isSyncing,
    isComputing,
    lastSyncAtMs,
    lastSyncResult,
    syncErrors,
    syncFailed,
    syncProgress,
    isCancelling,
    syncCancelled,
    lastSyncManual,
    pricing,
    pricingSaving,
    pricingCorrupted,
    pricingError,
    usageStats,
    maintenanceBusy,
    maintenanceError,
    errorMessage,
    accountId,
    accounts,
  ];
}

/// Cached-event loader + manual sync state for the usage page.
///
/// The cubit never scans CLI transcripts itself; [syncAll] does that and the
/// cubit hands the raw store to a [UsageDataWorker] afterwards. The event list
/// and every aggregation live in the worker; the UI isolate only sees the
/// resulting [UsageDashboard].
final class SessionUsageCubit extends Cubit<SessionUsageState> {
  SessionUsageCubit({
    required Future<UsageSource> Function() loadUsageSource,
    Future<int?> Function()? loadLastSyncAtMs,
    SessionUsageAccountCapability? accountUsage,
    required Future<UsageSyncResult> Function() syncAll,
    UsageSyncHandle Function()? startSync,
    UsageSyncHandle Function()? startFullSync,
    Future<UsagePricingLoad> Function()? loadPricing,
    Future<void> Function(List<UsagePriceRule> rules)? savePricing,
    Future<UsageStoreStats> Function()? loadUsageStats,
    Future<UsageCompactResult> Function({int? retainAfterMs})? compactUsage,
    required Future<List<AppSession>> Function() loadSessions,
    required Future<List<TeamProfile>> Function() loadTeams,
    Stream<void>? storageChanges,
    DateTime Function()? now,
    UsageDataWorker? worker,
  }) : _loadUsageSource = loadUsageSource,
       _loadLastSyncAtMs = loadLastSyncAtMs,
       _worker = worker ?? InlineUsageDataWorker(),
       _accountUsage = accountUsage,
       _syncAll = syncAll,
       _startSync = startSync,
       _startFullSync = startFullSync,
       _loadPricing = loadPricing,
       _savePricing = savePricing,
       _loadUsageStats = loadUsageStats,
       _compactUsage = compactUsage,
       _loadSessions = loadSessions,
       _loadTeams = loadTeams,
       _now = now ?? DateTime.now,
       super(SessionUsageState()) {
    _storageSub = storageChanges?.listen((_) {
      // Nothing is loaded until a usage surface asks for it. Boot reinstalls
      // the home plane before that, and reloading there would pull the whole
      // event store for a page nobody opened.
      if (state.status == SessionUsageStatus.initial) return;
      unawaited(reload());
    });
  }

  final Future<UsageSource> Function() _loadUsageSource;
  final Future<int?> Function()? _loadLastSyncAtMs;
  final UsageDataWorker _worker;
  final SessionUsageAccountCapability? _accountUsage;
  int _accountSyncGeneration = 0;
  Future<void>? _accountSyncFlight;
  final Future<UsageSyncResult> Function() _syncAll;
  final UsageSyncHandle Function()? _startSync;
  final UsageSyncHandle Function()? _startFullSync;
  final Future<UsagePricingLoad> Function()? _loadPricing;
  final Future<void> Function(List<UsagePriceRule> rules)? _savePricing;
  final Future<UsageStoreStats> Function()? _loadUsageStats;
  final Future<UsageCompactResult> Function({int? retainAfterMs})?
  _compactUsage;
  final Future<List<AppSession>> Function() _loadSessions;
  final Future<List<TeamProfile>> Function() _loadTeams;
  final DateTime Function() _now;

  StreamSubscription<void>? _storageSub;
  StreamSubscription<UsageSyncProgress>? _syncProgressSub;
  UsageSyncHandle? _activeHandle;
  Future<void>? _loadFlight;
  Future<void>? _syncFlight;
  bool _syncManual = true;
  bool _syncFull = false;
  UsagePricingCatalog _pricing = const UsagePricingCatalog();
  UsageAttribution _attribution = const UsageAttribution();
  final Map<String, UsageDashboard> _dashboards = {};
  int _computeGeneration = 0;

  Future<void> ensureLoaded() {
    if (state.status == SessionUsageStatus.ready ||
        state.status == SessionUsageStatus.loading) {
      return _loadFlight ?? Future<void>.value();
    }
    return _startLoad(emitLoading: true);
  }

  Future<void> reload() => _startLoad(emitLoading: false);

  Future<void> _startLoad({required bool emitLoading}) {
    final inFlight = _loadFlight;
    if (inFlight != null) return inFlight;

    if (emitLoading) {
      emit(
        state.copyWith(status: SessionUsageStatus.loading, clearError: true),
      );
    }

    final future = _loadInternal();
    _loadFlight = future;
    return future.whenComplete(() {
      if (identical(_loadFlight, future)) _loadFlight = null;
    });
  }

  Future<void> _loadInternal() async {
    try {
      final source = await _loadUsageSource();
      final sessions = await _loadSessions();
      final teams = await _loadTeams();
      final persistedLastSyncAtMs =
          await (_loadLastSyncAtMs?.call() ?? Future<int?>.value());
      var pricingCorrupted = false;
      UsagePricingCatalog pricing;
      final loadPricing = _loadPricing;
      if (loadPricing == null) {
        pricing = UsagePricingCatalog.builtIn();
      } else {
        try {
          final loaded = await loadPricing();
          pricing = UsagePricingCatalog(userRules: loaded.rules);
          pricingCorrupted = loaded.corrupted;
        } on Object {
          pricing = UsagePricingCatalog.builtIn();
          pricingCorrupted = true;
        }
      }
      if (isClosed) return;
      _attribution = UsageAttribution.fromSessionsAndTeams(
        sessions: sessions,
        teams: teams,
      );
      _pricing = pricing;
      final accounts =
          await (_accountUsage?.listAccounts() ??
              Future<List<SessionUsageAccount>>.value(const []));
      if (isClosed) return;
      final load = _usageLoad(source);
      final dashboard = await _worker.load(load);
      if (isClosed) return;
      _remember(load.filter, load.nowMs, dashboard);
      emit(
        state.copyWith(
          status: SessionUsageStatus.ready,
          dashboard: dashboard,
          pricing: pricing,
          pricingCorrupted: pricingCorrupted,
          accounts: accounts,
          lastSyncAtMs: state.lastSyncAtMs ?? persistedLastSyncAtMs,
          clearError: true,
        ),
      );
      // Account-backed rows arrive from capability caches; refresh them for
      // the current range in the background, then reload the events they produce.
      unawaited(_refreshAccountUsage());
    } catch (error, stackTrace) {
      AppLogger.instance.e(
        '[usage] load failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          status: state.hasData
              ? SessionUsageStatus.ready
              : SessionUsageStatus.error,
          errorMessage: '$error',
        ),
      );
    }
  }

  Future<void> sync({bool manual = true, bool full = false}) {
    final inFlight = _syncFlight;
    if (inFlight != null) return inFlight;

    _syncManual = manual;
    _syncFull = full;
    // The sync buttons cover account-backed usage too: the transcript scan and
    // the account refreshes run in sequence so one progress indicator covers both.
    final future = _syncInternal().then(
      (_) => _refreshAccountUsage(full: full),
    );
    _syncFlight = future;
    return future.whenComplete(() {
      if (identical(_syncFlight, future)) _syncFlight = null;
    });
  }

  Future<void> syncIfStale({Duration ttl = const Duration(minutes: 5)}) {
    final inFlight = _syncFlight;
    if (inFlight != null) return inFlight;

    final last = state.lastSyncAtMs;
    if (last != null &&
        _now().millisecondsSinceEpoch - last < ttl.inMilliseconds) {
      return Future<void>.value();
    }
    return sync(manual: false);
  }

  Future<void> fullSync() => sync(manual: true, full: true);

  void cancelSync() {
    final handle = _activeHandle;
    if (handle == null || state.isCancelling) return;
    emit(state.copyWith(isCancelling: true));
    handle.cancel();
  }

  Future<UsageSyncResult> _runSync() async {
    final starter = _syncFull ? (_startFullSync ?? _startSync) : _startSync;
    if (starter == null) return _syncAll();

    final handle = starter();
    _activeHandle = handle;
    var lastProgressEmitMs = 0;
    _syncProgressSub = handle.progress.listen((progress) {
      if (isClosed || !state.isSyncing) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final isFinal =
          progress.targetsTotal > 0 &&
          progress.targetsDone >= progress.targetsTotal;
      if (!isFinal && now - lastProgressEmitMs < 120) return;
      lastProgressEmitMs = now;
      if (state.syncProgress == progress) return;
      emit(state.copyWith(syncProgress: progress));
    });
    try {
      return await handle.done;
    } finally {
      final sub = _syncProgressSub;
      _syncProgressSub = null;
      _activeHandle = null;
      if (sub != null) unawaited(sub.cancel());
    }
  }

  Future<void> _syncInternal() async {
    if (isClosed) return;
    emit(
      state.copyWith(
        isSyncing: true,
        isCancelling: false,
        syncCancelled: false,
        clearSyncProgress: true,
        syncFailed: false,
        syncErrors: const [],
        clearError: true,
      ),
    );

    try {
      final result = await _runSync();
      if (result.inserted == 0 && result.updated == 0) {
        // The scan appended nothing, so the loaded dashboard is already
        // current. Reloading here would re-read the whole event store for no
        // visible change.
        if (isClosed) return;
        emit(
          state.copyWith(
            status: state.hasData ? SessionUsageStatus.ready : state.status,
            isSyncing: false,
            isCancelling: false,
            clearSyncProgress: true,
            lastSyncAtMs: _now().millisecondsSinceEpoch,
            lastSyncResult: result,
            syncErrors: result.errors,
            syncFailed: false,
            syncCancelled: result.cancelled,
            lastSyncManual: _syncManual,
            clearError: true,
          ),
        );
        return;
      }
      final source = await _loadUsageSource();
      final sessions = await _loadSessions();
      final teams = await _loadTeams();
      if (isClosed) return;
      _attribution = UsageAttribution.fromSessionsAndTeams(
        sessions: sessions,
        teams: teams,
      );
      final load = _usageLoad(source);
      final dashboard = await _worker.load(load);
      if (isClosed) return;
      _remember(load.filter, load.nowMs, dashboard);
      emit(
        state.copyWith(
          status: SessionUsageStatus.ready,
          dashboard: dashboard,
          isSyncing: false,
          isCancelling: false,
          clearSyncProgress: true,
          lastSyncAtMs: _now().millisecondsSinceEpoch,
          lastSyncResult: result,
          syncErrors: result.errors,
          syncFailed: false,
          syncCancelled: result.cancelled,
          lastSyncManual: _syncManual,
          clearError: true,
        ),
      );
    } catch (error, stackTrace) {
      AppLogger.instance.e(
        '[usage] sync failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          isSyncing: false,
          isCancelling: false,
          clearSyncProgress: true,
          syncFailed: true,
          syncCancelled: false,
          clearLastSyncResult: true,
        ),
      );
    }
  }

  void setRange(UsageRange range) {
    _updateFilter(range: range, clearCustomRange: true, liveEnd: false);
    unawaited(_refreshAccountUsage());
  }

  bool get _showsAccountRows =>
      state.cli == null || state.cli == _accountUsage?.agentId;

  bool get showsAccountFilter => _showsAccountRows && state.accounts.isNotEmpty;

  SessionUsageRangeWindow get _accountWindow => SessionUsageRangeWindow(
    preset: switch (state.range) {
      UsageRange.today => SessionUsageRangePreset.today,
      UsageRange.last24Hours => SessionUsageRangePreset.last24Hours,
      UsageRange.sevenDays => SessionUsageRangePreset.sevenDays,
      UsageRange.fourteenDays => SessionUsageRangePreset.fourteenDays,
      UsageRange.thirtyDays => SessionUsageRangePreset.thirtyDays,
      UsageRange.all => SessionUsageRangePreset.all,
      UsageRange.custom => SessionUsageRangePreset.custom,
    },
    startMs: state.customStartMs,
    endMs: state.customEndMs,
  );

  /// Refreshes account-backed usage for the current range, then reloads the
  /// events so the dashboard picks up the new rows.
  Future<void> _refreshAccountUsage({bool full = false}) {
    final capability = _accountUsage;
    if (capability == null || !_showsAccountRows) return Future<void>.value();
    final inFlight = _accountSyncFlight;
    if (inFlight != null && !full) return inFlight;
    final future = _runAccountRefresh(capability, full: full);
    _accountSyncFlight = future;
    return future.whenComplete(() {
      if (identical(_accountSyncFlight, future)) _accountSyncFlight = null;
    });
  }

  Future<void> _runAccountRefresh(
    SessionUsageAccountCapability capability, {
    required bool full,
  }) async {
    final generation = ++_accountSyncGeneration;
    try {
      await capability.refresh(_accountWindow, full: full);
    } on Object {
      return;
    }
    if (isClosed || generation != _accountSyncGeneration) return;
    try {
      final source = await _loadUsageSource();
      if (isClosed || generation != _accountSyncGeneration) return;
      final load = _usageLoad(source);
      final dashboard = await _worker.load(load);
      if (isClosed || generation != _accountSyncGeneration) return;
      _remember(load.filter, load.nowMs, dashboard);
      emit(state.copyWith(dashboard: dashboard, isComputing: false));
    } on Object {
      // Keep whatever the cache already produced.
    }
  }

  void setCustomRange({
    required int startMs,
    required int endMs,
    bool liveEnd = false,
  }) {
    _updateFilter(
      range: UsageRange.custom,
      customStartMs: startMs,
      customEndMs: endMs,
      liveEnd: liveEnd,
    );
    unawaited(_refreshAccountUsage());
  }

  void refreshRangeNow() {
    if (!state.liveEnd) return;
    _updateFilter();
  }

  void setCli(AgentId? cli) {
    final showsAccountRows = cli == null || cli == _accountUsage?.agentId;
    _updateFilter(
      cli: cli,
      clearCli: cli == null,
      clearAccount: !showsAccountRows,
    );
    unawaited(_refreshAccountUsage());
  }

  /// Filters the dashboard to one account; null means all of them.
  void setAccount(String? accountId) =>
      _updateFilter(accountId: accountId, clearAccount: accountId == null);

  void setGroupBy(UsageGroupBy groupBy) => _updateFilter(groupBy: groupBy);

  void setQuery(String query) => _updateFilter(query: query);

  void resetFilters() {
    _updateFilter(
      range: UsageRange.all,
      cli: null,
      clearCli: true,
      groupBy: UsageGroupBy.session,
      query: '',
      clearAccount: true,
      clearCustomRange: true,
      liveEnd: false,
    );
  }

  void clearSyncErrors() {
    emit(state.copyWith(syncErrors: const [], syncFailed: false));
  }

  void clearLoadError() => emit(state.copyWith(clearError: true));

  Future<void> savePricing(List<UsagePriceRule> rules) async {
    final saver = _savePricing;
    if (saver == null || state.pricingSaving) return;

    emit(state.copyWith(pricingSaving: true, clearPricingError: true));
    try {
      await saver(rules);
      if (isClosed) return;
      _pricing = UsagePricingCatalog(userRules: rules);
      final nowMs = _now().millisecondsSinceEpoch;
      final filter = _filterFor(state);
      final generation = ++_computeGeneration;
      final dashboard = await _worker.compute(filter, nowMs, pricing: _pricing);
      if (isClosed || generation != _computeGeneration) return;
      _remember(filter, nowMs, dashboard);
      emit(
        state.copyWith(
          pricing: _pricing,
          pricingSaving: false,
          pricingCorrupted: false,
          dashboard: dashboard,
          clearPricingError: true,
        ),
      );
    } on Object catch (error) {
      if (isClosed) return;
      emit(state.copyWith(pricingSaving: false, pricingError: '$error'));
    }
  }

  Future<void> resetPricing() => savePricing(const []);

  Future<void> loadMaintenanceStats() async {
    final loader = _loadUsageStats;
    if (loader == null || state.maintenanceBusy) return;
    emit(state.copyWith(maintenanceBusy: true, clearMaintenanceError: true));
    try {
      final stats = await loader();
      if (isClosed) return;
      emit(state.copyWith(usageStats: stats, maintenanceBusy: false));
    } on Object catch (error) {
      if (isClosed) return;
      emit(state.copyWith(maintenanceBusy: false, maintenanceError: '$error'));
    }
  }

  Future<bool> compactUsage({int? retainAfterMs}) async {
    final compactor = _compactUsage;
    if (compactor == null || state.maintenanceBusy || state.isSyncing) {
      return false;
    }
    emit(state.copyWith(maintenanceBusy: true, clearMaintenanceError: true));
    try {
      await compactor(retainAfterMs: retainAfterMs);
      await reload();
      final stats = await _loadUsageStats?.call();
      if (isClosed) return false;
      emit(
        state.copyWith(
          usageStats: stats,
          maintenanceBusy: false,
          clearMaintenanceError: true,
        ),
      );
      return true;
    } on Object catch (error) {
      if (isClosed) return false;
      emit(state.copyWith(maintenanceBusy: false, maintenanceError: '$error'));
      return false;
    }
  }

  void _updateFilter({
    UsageRange? range,
    AgentId? cli,
    bool clearCli = false,
    UsageGroupBy? groupBy,
    String? query,
    int? customStartMs,
    int? customEndMs,
    bool clearCustomRange = false,
    bool? liveEnd,
    String? accountId,
    bool clearAccount = false,
  }) {
    final next = state.copyWith(
      range: range,
      cli: cli,
      clearCli: clearCli,
      groupBy: groupBy,
      query: query,
      customStartMs: customStartMs,
      customEndMs: customEndMs,
      clearCustomRange: clearCustomRange,
      liveEnd: liveEnd,
      accountId: accountId,
      clearAccount: clearAccount,
    );
    final nowMs = _now().millisecondsSinceEpoch;
    final filter = _filterFor(next);
    final key = UsageDashboardEngine.keyFor(filter, nowMs);
    final cached = _dashboards[key];
    if (cached != null) {
      _computeGeneration++;
      emit(next.copyWith(dashboard: cached, isComputing: false));
      return;
    }
    final generation = ++_computeGeneration;
    emit(next.copyWith(isComputing: true));
    unawaited(_computeInWorker(generation, filter, nowMs, key));
  }

  UsageFilter _filterFor(SessionUsageState current) => UsageFilter(
    range: current.range,
    cli: current.cli,
    groupBy: current.groupBy,
    query: current.query,
    customStartMs: current.customStartMs,
    customEndMs: current.customEndMs,
    accountId: current.accountId,
    liveEnd: current.liveEnd,
  );

  UsageLoad _usageLoad(UsageSource source) => UsageLoad(
    source: source,
    attribution: _attribution,
    pricing: _pricing,
    filter: _filterFor(state),
    nowMs: _now().millisecondsSinceEpoch,
  );

  void _remember(UsageFilter filter, int nowMs, UsageDashboard dashboard) {
    _computeGeneration++;
    _dashboards.clear();
    _dashboards[UsageDashboardEngine.keyFor(filter, nowMs)] = dashboard;
  }

  void _cache(String key, UsageDashboard dashboard) {
    if (_dashboards.length >= 16) _dashboards.remove(_dashboards.keys.first);
    _dashboards[key] = dashboard;
  }

  Future<void> _computeInWorker(
    int generation,
    UsageFilter filter,
    int nowMs,
    String key,
  ) async {
    final dashboard = await _worker.compute(filter, nowMs);
    if (isClosed || generation != _computeGeneration) return;
    _cache(key, dashboard);
    emit(state.copyWith(dashboard: dashboard, isComputing: false));
  }

  @override
  Future<void> close() async {
    _activeHandle?.cancel();
    _activeHandle = null;
    final progressSub = _syncProgressSub;
    _syncProgressSub = null;
    if (progressSub != null) unawaited(progressSub.cancel());
    await _storageSub?.cancel();
    _storageSub = null;
    _worker.close();
    return super.close();
  }
}
