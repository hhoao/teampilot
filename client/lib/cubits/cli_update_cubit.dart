import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:teampilot_common/agent_id.dart';

import '../models/cli_update_entry.dart';
import '../services/cli/cli_update_checker.dart';
import '../services/cli/cli_version_display.dart';
import '../utils/logging/logger.dart';

enum CliUpdatePhase { idle, checking, ready, failed }

class CliUpdateState extends Equatable {
  const CliUpdateState({
    this.phase = CliUpdatePhase.idle,
    this.entries = const [],
    this.checkedCount = 0,
    this.planeId,
    this.lastCheckedAt,
    this.error,
    this.updating = const {},
  });

  final CliUpdatePhase phase;
  final List<CliUpdateEntry> entries;
  final int checkedCount;

  /// Plane id the current result belongs to.
  final String? planeId;
  final DateTime? lastCheckedAt;
  final String? error;
  final Set<AgentId> updating;

  bool isUpdating(AgentId cli) => updating.contains(cli);

  CliUpdateState copyWith({
    CliUpdatePhase? phase,
    List<CliUpdateEntry>? entries,
    int? checkedCount,
    String? planeId,
    DateTime? lastCheckedAt,
    String? error,
    bool clearError = false,
    Set<AgentId>? updating,
  }) {
    return CliUpdateState(
      phase: phase ?? this.phase,
      entries: entries ?? this.entries,
      checkedCount: checkedCount ?? this.checkedCount,
      planeId: planeId ?? this.planeId,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      error: clearError ? null : (error ?? this.error),
      updating: updating ?? this.updating,
    );
  }

  @override
  List<Object?> get props => [
    phase,
    entries,
    checkedCount,
    planeId,
    lastCheckedAt,
    error,
    updating,
  ];
}

typedef CliUpdateCheck =
    Future<CliUpdateCheckResult> Function(CliUpdatePlane plane);

class CliUpdateCubit extends Cubit<CliUpdateState> {
  CliUpdateCubit({required CliUpdateCheck check})
    : _check = check,
      super(const CliUpdateState());

  final CliUpdateCheck _check;
  Future<void>? _inFlight;
  CliUpdatePlane? _pendingPlane;
  var _generation = 0;

  /// Runs a check for [plane]; concurrent callers coalesce into one follow-up.
  ///
  /// A request that arrives while a check is running is remembered and replayed
  /// once after the active run settles, so a check requested right after local
  /// discovery completes is not dropped when it lands mid-probe.
  Future<void> check(CliUpdatePlane plane) {
    if (isClosed) return Future<void>.value();
    final existing = _inFlight;
    if (existing != null) {
      _pendingPlane = plane;
      return existing;
    }
    late final Future<void> future;
    future = _run(plane).whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
      final pending = _pendingPlane;
      if (pending != null && !isClosed) {
        _pendingPlane = null;
        unawaited(check(pending));
      }
    });
    _inFlight = future;
    return future;
  }

  Future<void> _run(CliUpdatePlane plane) async {
    final generation = ++_generation;
    if (isClosed) return;
    emit(
      state.copyWith(
        phase: CliUpdatePhase.checking,
        planeId: plane.id,
        clearError: true,
      ),
    );
    try {
      final result = await _check(plane);
      if (isClosed || generation != _generation) return;
      emit(
        state.copyWith(
          phase: CliUpdatePhase.ready,
          entries: result.entries,
          checkedCount: result.checkedCount,
          lastCheckedAt: DateTime.now(),
          clearError: true,
        ),
      );
    } catch (error) {
      appLogger.w('[cli-update] check failed: $error');
      if (isClosed || generation != _generation) return;
      emit(
        state.copyWith(phase: CliUpdatePhase.failed, error: error.toString()),
      );
    }
  }

  /// Drops the current plane's result. A stale in-flight run cannot write back.
  void clear() {
    _generation++;
    _inFlight = null;
    _pendingPlane = null;
    if (!isClosed) emit(const CliUpdateState());
  }

  void markUpdating(AgentId cli, bool updating) {
    if (isClosed || state.updating.contains(cli) == updating) return;
    final next = Set<AgentId>.of(state.updating);
    if (updating) {
      next.add(cli);
    } else {
      next.remove(cli);
    }
    emit(state.copyWith(updating: next));
  }

  /// Applies the version probed after an upgrade. Removes the entry when the
  /// installed version now matches the latest version.
  void applyInstalledVersion(AgentId cli, String? version) {
    if (isClosed || version == null || version.trim().isEmpty) return;
    final index = state.entries.indexWhere((entry) => entry.cli == cli);
    if (index < 0) return;
    final current = state.entries[index];
    final next = List<CliUpdateEntry>.of(state.entries);
    if (!isVersionUpdateAvailable(installed: version, latest: current.latest)) {
      next.removeAt(index);
    } else {
      next[index] = CliUpdateEntry(
        cli: current.cli,
        installed: version,
        latest: current.latest,
        executablePath: current.executablePath,
      );
    }
    emit(state.copyWith(entries: next));
  }
}
