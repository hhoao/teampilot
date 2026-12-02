import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/worktree_launch_status.dart';

/// The worktree process step: one phase row that evolves
/// creating → created/failed in place, expandable to its git log.
///
/// Rendered as a transcript `BlockEntry` (see `kTranscriptWorktreeStepKind`),
/// so it lives above the conversation and never needs top/bottom placement
/// special cases.
class WorktreeLaunchRows extends StatefulWidget {
  const WorktreeLaunchRows({required this.status, super.key});

  final WorktreeLaunchStatus status;

  @override
  State<WorktreeLaunchRows> createState() => _WorktreeLaunchRowsState();
}

class _WorktreeLaunchRowsState extends State<WorktreeLaunchRows> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final workspace = context.l10n.workspace;
    final phase = widget.status.phase;
    final title = phase == WorktreeLaunchPhase.created
        ? workspace.chatLandingWorktreeCreated
        : workspace.chatLandingCreatingWorktree;
    final log = widget.status.log;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorktreeLaunchRow(
          title: title,
          spinning: phase == WorktreeLaunchPhase.creating,
          expanded: _expanded,
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        if (_expanded)
          log.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    log,
                    style: TpTextStyles.of(
                      context,
                    ).smColored(Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
      ],
    );
  }
}

/// The live "starting task" indicator, shown at the transcript tail while a
/// created worktree's task is still connecting. Not expandable.
class WorktreeStartingRow extends StatelessWidget {
  const WorktreeStartingRow({super.key});

  @override
  Widget build(BuildContext context) {
    return _WorktreeLaunchRow(
      title: context.l10n.workspace.chatLandingStartingTask,
      spinning: true,
      onTap: null,
    );
  }
}

class _WorktreeLaunchRow extends StatelessWidget {
  const _WorktreeLaunchRow({
    required this.title,
    required this.spinning,
    required this.onTap,
    this.expanded = false,
  });

  final String title;
  final bool spinning;
  final VoidCallback? onTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinning) ...[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(
            title,
            style: TpTextStyles.of(context).smColored(scheme.onSurfaceVariant),
          ),
          if (onTap != null)
            RotatedBox(
              quarterTurns: expanded ? 1 : 0,
              child: Icon(
                Icons.chevron_right,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
    // Inside the thread SelectionArea. Status chrome is not transcript text,
    // and a selection gesture must not eat the expand tap.
    final Widget child = onTap == null
        ? row
        : InkWell(onTap: onTap, child: row);
    return SelectionContainer.disabled(child: child);
  }
}
