import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../services/storage_maintenance/storage_usage_models.dart';
import '../../utils/ui/format_bytes.dart';

/// Expanded list of deletable sessions, grouped by workspace.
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
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final byWorkspace = <String, List<SessionUsage>>{};
    for (final session in sessions) {
      byWorkspace
          .putIfAbsent(session.ref.workspaceId, () => <SessionUsage>[])
          .add(session);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in byWorkspace.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Text(
              entry.key,
              style: styles.smColored(cs.onSurfaceVariant),
            ),
          ),
          for (final session in entry.value)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 4, 20, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      session.ref.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: styles.smColored(cs.onSurface),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (measurable)
                    Text(
                      formatBytesSize(session.bytes.toDouble()),
                      style: styles.smColored(cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
