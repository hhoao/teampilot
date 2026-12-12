import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/format_bytes.dart';

/// Expanded list of deletable sessions, grouped by workspace.
///
/// Rows follow [TpPreferenceRow]'s inset geometry so the list reads as part of
/// the surrounding preference card; workspace groups are split by
/// [TpSeparator].
class StorageSessionList extends StatelessWidget {
  const StorageSessionList({
    required this.sessions,
    required this.measurable,
    super.key,
  });

  final List<SessionUsage> sessions;
  final bool measurable;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    final byWorkspace = <String, List<SessionUsage>>{};
    for (final session in sessions) {
      byWorkspace
          .putIfAbsent(session.ref.workspaceId, () => <SessionUsage>[])
          .add(session);
    }
    final groups = byWorkspace.entries.toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < groups.length; i++) ...[
          if (i > 0) TpSeparator(indent: spacing.lg, endIndent: spacing.lg),
          Padding(
            padding: EdgeInsets.fromLTRB(
              spacing.xl,
              spacing.sm,
              spacing.lg,
              spacing.xs,
            ),
            child: Text(
              groups[i].key,
              style: styles.xsColored(cs.onSurfaceVariant),
            ),
          ),
          for (final session in groups[i].value)
            _SessionRow(session: session, measurable: measurable),
        ],
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session, required this.measurable});

  final SessionUsage session;
  final bool measurable;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tpSpacing;
    final styles = TpTextStyles.of(context);
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        spacing.xl + spacing.sm,
        spacing.sm,
        spacing.lg,
        spacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: TpEllipsisText(
              session.ref.title,
              style: styles.smColored(cs.onSurface),
            ),
          ),
          if (measurable) ...[
            SizedBox(width: spacing.md),
            Text(
              formatBytesSize(session.bytes.toDouble()),
              style: styles.smColored(cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}
