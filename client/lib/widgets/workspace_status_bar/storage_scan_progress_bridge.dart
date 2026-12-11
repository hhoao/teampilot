import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/progress_activity_cubit.dart';
import '../../cubits/storage_maintenance_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/progress_activity.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';

/// Mirrors the Settings → Storage scan into the global progress activities so
/// the bottom status bar keeps showing it after the Settings page is closed.
///
/// Titles/subtitles are localized here because the cubit has no BuildContext.
/// The storage page still owns its header progress; this bridge is the
/// status-bar projection only.
class StorageScanProgressBridge extends StatefulWidget {
  const StorageScanProgressBridge({required this.child, super.key});

  static const activityId = 'storage-scan';

  final Widget child;

  @override
  State<StorageScanProgressBridge> createState() =>
      _StorageScanProgressBridgeState();
}

class _StorageScanProgressBridgeState extends State<StorageScanProgressBridge> {
  bool _active = false;
  bool _primed = false;
  bool _cancelRequested = false;
  StorageMaintenanceCubit? _storage;
  ProgressActivityCubit? _progress;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _storage = _maybeRead<StorageMaintenanceCubit>();
    _progress = _maybeRead<ProgressActivityCubit>();
    if (_primed || _storage == null || _progress == null) return;
    _primed = true;
    // A scan may already be in flight when the home shell mounts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final storage = _storage;
      if (storage != null) _handle(storage.state);
    });
  }

  T? _maybeRead<T extends Object>() {
    try {
      return context.read<T>();
    } on Object {
      return null;
    }
  }

  void _handle(StorageMaintenanceState state) {
    if (!mounted) return;
    final progressCubit = _progress;
    if (progressCubit == null) return;
    if (state.phase == StoragePhase.scanning) {
      _cancelRequested = false;
      final l10n = context.l10n.storage;
      final progress = state.scanProgress;
      final subtitle = progress?.stage == StorageScanStage.measuring
          ? l10n.progressMeasuring(
              done: progress?.done ?? 0,
              total: progress?.total ?? 0,
            )
          : l10n.progressEnumerating(
              done: progress?.done ?? 0,
              total: progress?.total ?? 0,
            );
      final fraction = _fraction(progress);
      if (!_active) {
        _active = true;
        final now = DateTime.now();
        progressCubit.start(
          ProgressActivity(
            id: StorageScanProgressBridge.activityId,
            kind: ProgressActivityKind.storageScan,
            title: l10n.progressTitle,
            subtitle: subtitle,
            phase: ProgressActivityPhase.running,
            fraction: fraction,
            cancellable: true,
            createdAt: now,
            updatedAt: now,
          ),
          onCancelRequested: () {
            _cancelRequested = true;
            _storage?.cancelScan();
          },
        );
      } else {
        progressCubit.update(
          StorageScanProgressBridge.activityId,
          subtitle: subtitle,
          fraction: fraction,
          clearFraction: fraction == null,
        );
      }
      return;
    }

    if (!_active) return;
    _active = false;
    final outcome = _cancelRequested
        ? ProgressActivityPhase.cancelled
        : state.phase == StoragePhase.failed
        ? ProgressActivityPhase.failed
        : ProgressActivityPhase.succeeded;
    _cancelRequested = false;
    progressCubit.complete(
      StorageScanProgressBridge.activityId,
      outcome: outcome,
      recordHistory: false,
    );
  }

  double? _fraction(StorageScanProgress? progress) {
    if (progress == null || progress.total <= 0) return null;
    return (progress.done / progress.total).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    if (_storage == null || _progress == null) return widget.child;
    return BlocListener<StorageMaintenanceCubit, StorageMaintenanceState>(
      listenWhen: (previous, current) =>
          previous.phase != current.phase ||
          !identical(previous.scanProgress, current.scanProgress),
      listener: (context, state) => _handle(state),
      child: widget.child,
    );
  }
}
