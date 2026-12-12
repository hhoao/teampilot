import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/storage_maintenance_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/ui/format_bytes.dart';
import 'storage_dialogs.dart';

/// Total / progress / notes block at the top of the storage card.
class StorageHeaderBlock extends StatelessWidget {
  const StorageHeaderBlock({required this.state, super.key});

  final StorageMaintenanceState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final usage = state.usage;
    final progress = state.scanProgress;
    final scanning = state.phase == StoragePhase.scanning && progress != null;
    final enumerating =
        progress != null &&
        state.phase == StoragePhase.scanning &&
        progress.stage == StorageScanStage.enumerating;
    final totalText = usage == null
        ? null
        : usage.measurable
        ? l10n.headerTotal(
            size: formatBytesSize(usage.totalBytes.toDouble()),
            sessions: usage.sessionCount,
          )
        : l10n.headerTotalRemote(sessions: usage.sessionCount);
    final stageText = scanning
        ? enumerating
              ? l10n.loadingSessionList
              : '${l10n.scanning(done: progress.done, total: progress.total)}'
                    ' · ${l10n.scannedSoFar(size: formatBytesSize(progress.bytes.toDouble()))}'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          totalText ?? stageText ?? l10n.scanning(done: 0, total: 0),
          style: styles.mdSemiboldColored(cs.onSurface),
        ),
        if (scanning) ...[
          SizedBox(height: spacing.sm),
          LinearProgressIndicator(
            value: enumerating || progress.total == 0
                ? null
                : progress.done / progress.total,
          ),
        ],
        if (totalText != null && stageText != null) ...[
          SizedBox(height: spacing.xs),
          Text(stageText, style: styles.smColored(cs.onSurfaceVariant)),
        ],
        if (state.phase == StoragePhase.ready && state.cacheHits > 0) ...[
          SizedBox(height: spacing.xs),
          Text(
            l10n.cacheReused(count: state.cacheHits),
            style: styles.smColored(cs.onSurfaceVariant),
          ),
        ],
        if (usage != null && !usage.measurable) ...[
          SizedBox(height: spacing.xs),
          Text(
            l10n.remoteNoSizes,
            style: styles.smColored(cs.onSurfaceVariant),
          ),
        ],
        if (state.phase == StoragePhase.failed) ...[
          SizedBox(height: spacing.xs),
          Text(l10n.scanFailed, style: styles.smColored(cs.error)),
        ],
      ],
    );
  }
}

/// Time-range chips for the "old sessions" cutoff.
class StorageCutoffChips extends StatelessWidget {
  const StorageCutoffChips({
    required this.state,
    required this.onCutoff,
    super.key,
  });

  final StorageMaintenanceState state;
  final ValueChanged<int> onCutoff;

  static const _presets = [7, 30, 90, 365];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final spacing = context.tpSpacing;
    final labelStyle = TpTextStyles.of(context).sm;
    return Wrap(
      spacing: spacing.sm,
      runSpacing: spacing.sm,
      children: [
        for (final days in _presets)
          ChoiceChip(
            label: Text(_cutoffLabel(context, days)),
            labelStyle: labelStyle,
            selected: state.cutoffDays == days,
            onSelected: (_) => onCutoff(days),
          ),
        ChoiceChip(
          label: Text(l10n.cutoffMore),
          labelStyle: labelStyle,
          selected: !_presets.contains(state.cutoffDays),
          onSelected: (_) async {
            final days = await showStorageCutoffDialog(
              context,
              state.cutoffDays,
            );
            if (days != null) onCutoff(days);
          },
        ),
      ],
    );
  }

  String _cutoffLabel(BuildContext context, int days) {
    final l10n = context.l10n.storage;
    return switch (days) {
      7 => l10n.cutoff7,
      30 => l10n.cutoff30,
      90 => l10n.cutoff90,
      365 => l10n.cutoff365,
      _ => l10n.cutoffDays(days: days),
    };
  }
}

/// Bottom action row: refresh / recalculate on the left, clean on the right.
class StorageActionFooter extends StatelessWidget {
  const StorageActionFooter({
    required this.state,
    required this.onRefresh,
    required this.onRecalculate,
    required this.onClean,
    super.key,
  });

  final StorageMaintenanceState state;
  final VoidCallback onRefresh;
  final VoidCallback onRecalculate;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final spacing = context.tpSpacing;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.lg,
        spacing.md,
        spacing.lg,
        spacing.lg,
      ),
      child: Row(
        children: [
          TpButton(
            key: AppKeys.storageRefreshButton,
            variant: TpButtonVariant.ghost,
            onPressed: state.busy ? null : onRefresh,
            child: Text(l10n.refresh),
          ),
          SizedBox(width: spacing.xs),
          TpButton(
            key: AppKeys.storageRecalculateButton,
            variant: TpButtonVariant.ghost,
            onPressed: state.busy ? null : onRecalculate,
            child: Text(l10n.recalculate),
          ),
          const Spacer(),
          TpButton(
            key: AppKeys.storageCleanupButton,
            variant: TpButtonVariant.primary,
            onPressed: state.canClean ? onClean : null,
            child: Text(
              state.phase == StoragePhase.cleaning
                  ? l10n.cleaning(
                      done: state.cleanupProgress?.done ?? 0,
                      total: state.cleanupProgress?.total ?? 0,
                    )
                  : l10n.clean,
            ),
          ),
        ],
      ),
    );
  }
}
