import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/diff/diff_model.dart';
import 'diff_git_actions.dart';
import 'diff_palette.dart';

/// Change rail on the left edge of the unified diff.
///
/// Each [DiffBlock] gets a thin vertical line tinted by its kind. Hovering the
/// rail reveals that block's `+` / `↺` / `−` controls, mirroring the JetBrains
/// change gutter. Android has no hover, so the controls stay visible there.
class DiffHunkActionGutter extends StatefulWidget {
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

  static const double width = 24;
  static const double _button = 20;
  static const double _lineWidth = 2;

  final DiffResult result;

  /// Blocks in the gutter's visual-line coordinates; drives line placement.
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
  State<DiffHunkActionGutter> createState() => _DiffHunkActionGutterState();
}

class _DiffHunkActionGutterState extends State<DiffHunkActionGutter> {
  int? _hovered;

  List<DiffBlock> get _actionBlocks => widget.actionBlocks ?? widget.blocks;

  double _top(DiffBlock block) =>
      widget.topPadding +
      block.startRow * widget.lineHeight -
      widget.scrollOffset;

  double _height(DiffBlock block) =>
      (block.endRow - block.startRow + 1) * widget.lineHeight;

  int _actionCount(DiffBlock action) {
    var count = 0;
    if (widget.actions.onRevertHunk != null) count++;
    if (widget.actions.onStageHunk != null) count++;
    if (widget.actions.onUnstageHunk != null) count++;
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final anchors = diffAnchorsFor(cs);
    final alwaysVisible = defaultTargetPlatform == TargetPlatform.android;
    return SizedBox(
      width: DiffHunkActionGutter.width,
      child: ClipRect(
        child: MouseRegion(
          onHover: (event) => _updateHover(event.localPosition.dy),
          onExit: (_) => _setHovered(null),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < widget.blocks.length; i++) ...[
                _line(cs, anchors, widget.blocks[i]),
                if (alwaysVisible || _hovered == i)
                  _controls(context, widget.blocks[i], _actionBlocks[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _updateHover(double y) {
    int? index;
    for (var i = 0; i < widget.blocks.length; i++) {
      final top = _top(widget.blocks[i]);
      if (y >= top && y < top + _height(widget.blocks[i])) {
        index = i;
        break;
      }
    }
    if (index == null) {
      // The controls can extend past the block itself (a one-line block has no
      // room for two buttons); keep them alive while the pointer is over them.
      for (var i = 0; i < widget.blocks.length; i++) {
        final top = _top(widget.blocks[i]);
        final bottom =
            top +
            math.max(
              _height(widget.blocks[i]),
              _actionCount(_actionBlocks[i]) * DiffHunkActionGutter._button,
            );
        if (y >= top && y < bottom) {
          index = i;
          break;
        }
      }
    }
    _setHovered(index);
  }

  void _setHovered(int? index) {
    if (_hovered == index) return;
    setState(() => _hovered = index);
  }

  Widget _line(
    ColorScheme cs,
    ({Color add, Color remove}) anchors,
    DiffBlock block,
  ) {
    final color = switch (block.kind) {
      DiffRowKind.insert => anchors.add,
      DiffRowKind.delete => anchors.remove,
      DiffRowKind.modify => cs.primary,
      DiffRowKind.equal => cs.outlineVariant,
    };
    return Positioned(
      top: _top(block),
      height: _height(block),
      right: 1,
      child: Container(
        width: DiffHunkActionGutter._lineWidth,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }

  Widget _controls(BuildContext context, DiffBlock block, DiffBlock action) {
    final buttons = _buttons(context, block, action);
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Positioned(
      top: _top(block),
      left: 0,
      child: Column(mainAxisSize: MainAxisSize.min, children: buttons),
    );
  }

  List<Widget> _buttons(
    BuildContext context,
    DiffBlock block,
    DiffBlock action,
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
          enabled: !widget.actions.busy,
          onTap: () => unawaited(callback(widget.result, action)),
        ),
      );
    }

    add(
      key: 'diff-revert-hunk-${block.startRow}',
      icon: Icons.undo,
      tooltip: l10n.git.revertHunk,
      callback: widget.actions.onRevertHunk,
    );
    add(
      key: 'diff-stage-hunk-${block.startRow}',
      icon: Icons.add,
      tooltip: l10n.git.stageHunk,
      callback: widget.actions.onStageHunk,
    );
    add(
      key: 'diff-unstage-hunk-${block.startRow}',
      icon: Icons.remove,
      tooltip: l10n.git.unstageHunk,
      callback: widget.actions.onUnstageHunk,
    );
    return row;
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
