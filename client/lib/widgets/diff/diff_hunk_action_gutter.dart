import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/diff/diff_model.dart';
import 'diff_git_actions.dart';

/// `+` / `>>` / `−` controls aligned to each diff block.
///
/// Reused by the side-by-side ribbon and the unified rail so both layouts keep
/// identical hit targets and keys.
class DiffHunkActionGutter extends StatelessWidget {
  const DiffHunkActionGutter({
    required this.result,
    required this.blocks,
    required this.scrollOffset,
    required this.lineHeight,
    required this.topPadding,
    this.actions = const DiffGitActions(),
    this.actionBlocks,
    super.key,
  });

  static const double width = 56;
  static const double _button = 20;

  final DiffResult result;

  /// Blocks in the gutter's visual-line coordinates; drives button placement.
  final List<DiffBlock> blocks;

  /// Blocks in [DiffResult.rows] coordinates passed to the callbacks. The
  /// unified view needs this because its visual lines differ from raw rows (a
  /// `modify` row renders two lines). Defaults to [blocks] when identical.
  /// The two lists are 1:1 and in the same order.
  final List<DiffBlock>? actionBlocks;

  final double scrollOffset;
  final double lineHeight;
  final double topPadding;
  final DiffGitActions actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final actions = actionBlocks ?? blocks;
    return SizedBox(
      width: width,
      child: ClipRect(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = 0; i < blocks.length; i++)
              Positioned(
                top:
                    topPadding +
                    ((blocks[i].startRow + blocks[i].endRow) / 2) * lineHeight -
                    scrollOffset -
                    _button / 2,
                right: 8,
                child: _blockActions(context, blocks[i], actions[i], cs),
              ),
          ],
        ),
      ),
    );
  }

  Widget _blockActions(
    BuildContext context,
    DiffBlock block,
    DiffBlock action,
    ColorScheme cs,
  ) {
    final l10n = context.l10n;
    final row = <Widget>[];
    void add({
      required String key,
      required IconData icon,
      required String tooltip,
      required Future<void> Function(DiffResult, DiffBlock)? callback,
    }) {
      if (callback == null) return;
      row.add(
        _GutterButton(
          key: Key(key),
          icon: icon,
          tooltip: tooltip,
          enabled: !actions.busy,
          onTap: () => unawaited(callback(result, action)),
        ),
      );
    }

    add(
      key: 'diff-stage-hunk-${block.startRow}',
      icon: Icons.add,
      tooltip: l10n.git.stageHunk,
      callback: actions.onStageHunk,
    );
    add(
      key: 'diff-revert-hunk-${block.startRow}',
      icon: Icons.unfold_more,
      tooltip: l10n.git.revertHunk,
      callback: actions.onRevertHunk,
    );
    add(
      key: 'diff-unstage-hunk-${block.startRow}',
      icon: Icons.remove,
      tooltip: l10n.git.unstageHunk,
      callback: actions.onUnstageHunk,
    );
    if (row.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: row);
  }
}

class _GutterButton extends StatelessWidget {
  const _GutterButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TpIconButton(
      icon: icon,
      tooltip: tooltip,
      size: DiffHunkActionGutter._button,
      compact: true,
      color: Theme.of(context).colorScheme.tpIconMuted,
      enabled: enabled,
      onTap: enabled ? onTap : null,
    );
  }
}
