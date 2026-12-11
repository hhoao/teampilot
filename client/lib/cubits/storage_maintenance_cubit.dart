import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../services/storage_maintenance/storage_cleanup_service.dart';
import '../services/storage_maintenance/storage_maintenance_settings_store.dart';
import '../services/storage_maintenance/storage_scan_service.dart';
import '../services/storage_maintenance/storage_usage_models.dart';
import '../utils/logging/logger.dart';

enum StoragePhase { idle, scanning, ready, cleaning, failed }

class StorageMaintenanceState extends Equatable {
  const StorageMaintenanceState({
    this.phase = StoragePhase.idle,
    this.usage,
    this.selected = StorageMaintenanceCubit.defaultSelection,
    this.cutoffDays = 30,
    this.scanProgress,
    this.cleanupProgress,
    this.lastReport,
    this.error,
    this.autoEnabled = false,
    this.lastAutoRunAt = 0,
    this.expanded = false,
  });

  final StoragePhase phase;
  final StorageUsage? usage;
  final Set<StorageCategory> selected;
  final int cutoffDays;
  final StorageScanProgress? scanProgress;
  final CleanupProgress? cleanupProgress;
  final CleanupReport? lastReport;
  final String? error;
  final bool autoEnabled;
  final int lastAutoRunAt;
  final bool expanded;

  bool get busy =>
      phase == StoragePhase.scanning || phase == StoragePhase.cleaning;

  bool get canClean =>
      !busy && selected.isNotEmpty && (usage?.sessionCount ?? 0) > 0;

  bool get measurable => usage?.measurable ?? true;

  /// Sessions served from the persisted cursor store in the last scan.
  int get cacheHits => usage?.cacheHits ?? 0;

  int get oldSessionCount =>
      usage?.oldSessionCandidates(cutoffDays).length ?? 0;

  int categoryBytes(StorageCategory category) {
    final usage = this.usage;
    if (usage == null || !usage.measurable) return 0;
    return switch (category) {
      StorageCategory.oldSessions => usage.oldSessionBytes(cutoffDays),
      StorageCategory.runtimeLogs => usage.runtimeLogBytesBefore(cutoffDays),
      StorageCategory.cliCaches => usage.cliCacheBytesBefore(cutoffDays),
    };
  }

  /// Bytes the current selection will actually free.
  ///
  /// The retention window scopes all three categories: only sessions with
  /// `updatedAt < cutoff` are considered for logs and caches. When old
  /// sessions are selected, a candidate's whole size already contains its own
  /// logs and caches, so those are only counted for the sessions that are not
  /// candidates; otherwise they would be counted twice. When old sessions are
  /// not selected, a candidate's logs and caches are still cleared by the
  /// disposable categories and must be counted.
  int get selectedBytes {
    final usage = this.usage;
    if (usage == null || !usage.measurable) return 0;
    final oldSelected = selected.contains(StorageCategory.oldSessions);
    final candidates = usage.oldSessionCandidates(cutoffDays);
    final candidateIds = {
      for (final session in candidates) session.ref.sessionId,
    };
    var total = 0;
    if (oldSelected) {
      total += candidates.fold(0, (sum, session) => sum + session.bytes);
    }
    for (final session in usage.sessionsBefore(cutoffDays)) {
      if (oldSelected && candidateIds.contains(session.ref.sessionId)) {
        continue;
      }
      if (selected.contains(StorageCategory.runtimeLogs)) {
        total += session.logBytes;
      }
      if (selected.contains(StorageCategory.cliCaches)) {
        total += session.cacheBytes;
      }
    }
    return total;
  }

  StorageMaintenanceState copyWith({
    StoragePhase? phase,
    StorageUsage? usage,
    Set<StorageCategory>? selected,
    int? cutoffDays,
    StorageScanProgress? scanProgress,
    CleanupProgress? cleanupProgress,
    CleanupReport? lastReport,
    String? error,
    bool clearError = false,
    bool? autoEnabled,
    int? lastAutoRunAt,
    bool? expanded,
  }) {
    return StorageMaintenanceState(
      phase: phase ?? this.phase,
      usage: usage ?? this.usage,
      selected: selected ?? this.selected,
      cutoffDays: cutoffDays ?? this.cutoffDays,
      scanProgress: scanProgress ?? this.scanProgress,
      cleanupProgress: cleanupProgress ?? this.cleanupProgress,
      lastReport: lastReport ?? this.lastReport,
      error: clearError ? null : (error ?? this.error),
      autoEnabled: autoEnabled ?? this.autoEnabled,
      lastAutoRunAt: lastAutoRunAt ?? this.lastAutoRunAt,
      expanded: expanded ?? this.expanded,
    );
  }

  @override
  List<Object?> get props => [
    phase,
    usage,
    Object.hashAllUnordered(selected),
    cutoffDays,
    scanProgress,
    cleanupProgress,
    lastReport,
    error,
    autoEnabled,
    lastAutoRunAt,
    expanded,
  ];
}

class StorageMaintenanceCubit extends Cubit<StorageMaintenanceState> {
  StorageMaintenanceCubit({
    required this.scanService,
    required this.cleanupService,
    required this.settingsStore,
  }) : super(const StorageMaintenanceState());

  final StorageScanService scanService;
  final StorageCleanupService cleanupService;
  final StorageMaintenanceSettingsStore settingsStore;

  /// Progress is throttled to ~10 emits/s, but stage changes and the final
  /// entry always go through so the header never freezes on an old stage.
  static const Duration _progressInterval = Duration(milliseconds: 100);

  var _scanToken = 0;
  var _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
  StorageScanStage? _lastProgressStage;
  var _loadRequested = false;

  /// Entry-point selection: 旧会话 is always opt-in.
  static const Set<StorageCategory> defaultSelection = {
    StorageCategory.runtimeLogs,
    StorageCategory.cliCaches,
  };

  void resetSelection() {
    if (state.phase == StoragePhase.cleaning) return;
    emit(state.copyWith(selected: defaultSelection));
  }

  /// Runs the first load exactly once, and only while still [StoragePhase.idle].
  ///
  /// The Settings page calls this from `initState`; mounting the section twice
  /// (rebuilds, navigation) must not restart the scan.
  Future<void> ensureLoaded() async {
    if (_loadRequested || state.phase != StoragePhase.idle) return;
    _loadRequested = true;
    await load();
  }

  /// Cancels an in-flight scan and restores the previous usage.
  ///
  /// Bumping the token makes the pending [StorageScanService.scan] result a
  /// no-op. Cleanup is untouched: [runCleanup] owns its own lifetime.
  void cancelScan() {
    if (state.phase != StoragePhase.scanning) return;
    ++_scanToken;
    final usage = state.usage;
    emit(
      state.copyWith(
        phase: usage == null ? StoragePhase.idle : StoragePhase.ready,
      ),
    );
  }

  Future<void> load() async {
    final settings = await settingsStore.load();
    if (isClosed) return;
    emit(
      state.copyWith(
        cutoffDays: settings.cutoffDays,
        autoEnabled: settings.autoEnabled,
        lastAutoRunAt: settings.lastRunAt,
      ),
    );
    await _scan();
  }

  Future<void> refresh() => _scan();

  /// Full re-walk: ignores every persisted cursor (`重新计算`).
  Future<void> recalculate() => _scan(force: true);

  Future<void> _scan({bool force = false}) async {
    final token = ++_scanToken;
    _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastProgressStage = null;
    emit(state.copyWith(phase: StoragePhase.scanning));
    try {
      final usage = await scanService.scan(
        isCancelled: () => isClosed || token != _scanToken,
        force: force,
        onProgress: (progress) {
          if (isClosed || token != _scanToken) return;
          final now = DateTime.now();
          final stageChanged = progress.stage != _lastProgressStage;
          final finished = progress.done == progress.total;
          if (!stageChanged &&
              !finished &&
              now.difference(_lastProgressAt) < _progressInterval) {
            return;
          }
          _lastProgressAt = now;
          _lastProgressStage = progress.stage;
          emit(state.copyWith(scanProgress: progress));
        },
      );
      if (isClosed || token != _scanToken) return;
      emit(
        state.copyWith(
          phase: StoragePhase.ready,
          usage: usage,
          clearError: true,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || token != _scanToken) return;
      appLogger.e(
        '[storage] scan failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(state.copyWith(phase: StoragePhase.failed, error: '$error'));
    }
  }

  void setCutoffDays(int days) {
    if (days == state.cutoffDays || days < 1) return;
    emit(state.copyWith(cutoffDays: days));
    unawaited(_persist());
  }

  void toggleCategory(StorageCategory category, bool selected) {
    final next = {...state.selected};
    if (selected) {
      next.add(category);
    } else {
      next.remove(category);
    }
    emit(state.copyWith(selected: next));
  }

  void toggleExpanded() => emit(state.copyWith(expanded: !state.expanded));

  Future<void> setAutoEnabled(bool enabled) async {
    emit(state.copyWith(autoEnabled: enabled));
    await _persist();
  }

  Future<void> _persist() {
    return settingsStore.save(
      StorageMaintenanceSettings(
        autoEnabled: state.autoEnabled,
        lastRunAt: state.lastAutoRunAt,
        cutoffDays: state.cutoffDays,
      ),
    );
  }

  Future<void> runCleanup() async {
    final usage = state.usage;
    if (usage == null || !state.canClean) return;
    final selected = state.selected;
    emit(
      state.copyWith(
        phase: StoragePhase.cleaning,
        cleanupProgress: const CleanupProgress(done: 0, total: 0),
      ),
    );
    try {
      var report = const CleanupReport();
      final candidates = selected.contains(StorageCategory.oldSessions)
          ? usage.oldSessionCandidates(state.cutoffDays)
          : const <SessionUsage>[];
      if (candidates.isNotEmpty) {
        report = report.merge(
          await cleanupService.deleteSessions(
            candidates,
            onProgress: _onCleanupProgress,
            isCancelled: () => isClosed,
          ),
        );
      }
      final disposable = selected
          .where((category) => category != StorageCategory.oldSessions)
          .toSet();
      if (disposable.isNotEmpty) {
        final deleted = {for (final c in candidates) c.ref.sessionId};
        // The retention window scopes the disposable categories too: a session
        // newer than the cutoff keeps its logs and caches even when those
        // categories are selected.
        final remaining = [
          for (final session in usage.sessionsBefore(state.cutoffDays))
            if (!deleted.contains(session.ref.sessionId)) session.ref,
        ];
        report = report.merge(
          await cleanupService.clearDisposable(
            categories: disposable,
            sessions: remaining,
            onProgress: _onCleanupProgress,
            isCancelled: () => isClosed,
          ),
        );
      }
      if (isClosed) return;
      emit(state.copyWith(phase: StoragePhase.ready, lastReport: report));
      await _scan();
    } on Object catch (error, stackTrace) {
      if (isClosed) return;
      appLogger.e(
        '[storage] cleanup failed',
        error: error,
        stackTrace: stackTrace,
      );
      emit(state.copyWith(phase: StoragePhase.failed, error: '$error'));
    }
  }

  void _onCleanupProgress(CleanupProgress progress) {
    if (isClosed) return;
    emit(state.copyWith(cleanupProgress: progress));
  }
}
