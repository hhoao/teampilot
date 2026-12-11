import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/app_keys.dart';
import '../../utils/ui/format_bytes.dart';

/// One selectable storage category rendered on the Tp preference-row shell.
class StorageCategoryRow extends StatelessWidget {
  const StorageCategoryRow({
    required this.title,
    required this.subtitle,
    required this.bytes,
    required this.measurable,
    required this.selected,
    required this.onChanged,
    this.expandButton,
    this.showDividerBelow = true,
    super.key,
  });

  final String title;
  final String subtitle;
  final int bytes;
  final bool measurable;
  final bool selected;
  final ValueChanged<bool> onChanged;
  final Widget? expandButton;
  final bool showDividerBelow;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    return TpPreferenceRow(
      title: title,
      subtitle: subtitle,
      titleLeading: Checkbox(
        value: selected,
        onChanged: (value) => onChanged(value ?? false),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            measurable ? formatBytesSize(bytes.toDouble()) : '—',
            style: styles.smMediumColored(cs.onSurfaceVariant),
          ),
          if (expandButton != null) ...[
            SizedBox(width: spacing.xs),
            expandButton!,
          ],
        ],
      ),
      showDividerBelow: showDividerBelow,
    );
  }
}

/// Toggle that controls the weekly automatic cleanup, shown under the main card.
class StorageAutoCleanCard extends StatelessWidget {
  const StorageAutoCleanCard({
    required this.autoEnabled,
    required this.lastAutoRunAt,
    required this.onChanged,
    super.key,
  });

  final bool autoEnabled;
  final int lastAutoRunAt;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final lastRunText = lastAutoRunAt == 0
        ? l10n.autoNever
        : l10n.autoLastRun(date: _formatDate(lastAutoRunAt));
    return TpCard.outlined(
      child: TpPreferenceRow(
        title: l10n.autoTitle,
        subtitle: l10n.autoSubtitle,
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Switch(
              key: AppKeys.storageAutoCleanSwitch,
              value: autoEnabled,
              onChanged: onChanged,
            ),
            Text(lastRunText, style: styles.xsColored(cs.onSurfaceVariant)),
          ],
        ),
        showDividerBelow: false,
      ),
    );
  }
}

/// Outcome of the last cleanup: a status badge plus a single detail line.
class StorageResultBanner extends StatelessWidget {
  const StorageResultBanner({required this.report, super.key});

  final CleanupReport report;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.storage;
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final failed = report.failures.isNotEmpty;
    final detail = [
      if (report.skippedBusy > 0)
        l10n.reportSkippedBusy(count: report.skippedBusy),
      if (failed) l10n.reportFailures(count: report.failures.length),
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.lg,
        spacing.sm,
        spacing.lg,
        spacing.sm,
      ),
      child: Row(
        children: [
          TpStatusBadge(
            label: l10n.reportReleased(
              size: formatBytesSize(report.releasedBytes.toDouble()),
            ),
            icon: failed ? Icons.error_outline : Icons.check_circle_outline,
            tone: failed
                ? TpStatusBadgeTone.warning
                : TpStatusBadgeTone.success,
          ),
          if (detail.isNotEmpty) ...[
            SizedBox(width: spacing.sm),
            Expanded(
              child: Text(
                detail,
                style: styles.smColored(
                  failed ? cs.error : cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _formatDate(int milliseconds) {
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
