import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class TreeIndentGuideLayout {
  TreeIndentGuideLayout._(this._branchStarts);

  final Set<(String, int)> _branchStarts;

  factory TreeIndentGuideLayout.fromRows({
    required List<({String path, int depth})> rows,
  }) {
    final branchStarts = <(String, int)>{};
    for (var index = 0; index < rows.length - 1; index++) {
      if (rows[index + 1].depth == rows[index].depth + 1) {
        branchStarts.add((rows[index].path, rows[index].depth));
      }
    }
    return TreeIndentGuideLayout._(branchStarts);
  }

  List<int> ancestorLevelsFor(int depth) =>
      List<int>.generate(depth, (level) => level);

  bool startsBranchAt({required String path, required int depth}) =>
      _branchStarts.contains((path, depth));
}

class TreeIndentGuides extends StatelessWidget {
  const TreeIndentGuides({
    required this.layout,
    required this.path,
    required this.depth,
    required this.indentWidth,
    required this.lineOffset,
    required this.child,
    this.horizontalOffset = 0,
    this.repaint,
    this.offsetBuilder,
    super.key,
  });

  final TreeIndentGuideLayout layout;
  final String path;
  final int depth;
  final double indentWidth;
  final double lineOffset;
  final double horizontalOffset;
  final Listenable? repaint;
  final double Function()? offsetBuilder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final ancestorLevels = layout.ancestorLevelsFor(depth);
    final continues = layout.startsBranchAt(path: path, depth: depth);
    if (ancestorLevels.isEmpty && !continues) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TreeIndentGuidePainter(
                ancestorLevels: ancestorLevels,
                continues: continues,
                depth: depth,
                indentWidth: indentWidth,
                lineOffset: lineOffset,
                horizontalOffset: horizontalOffset,
                repaint: repaint,
                offsetBuilder: offsetBuilder,
                color: colorScheme.outlineVariant.withValues(
                  alpha: colorScheme.brightness == Brightness.dark
                      ? 0.22
                      : 0.28,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TreeIndentGuidePainter extends CustomPainter {
  const _TreeIndentGuidePainter({
    required this.ancestorLevels,
    required this.continues,
    required this.depth,
    required this.indentWidth,
    required this.lineOffset,
    required this.horizontalOffset,
    required this.color,
    super.repaint,
    this.offsetBuilder,
  });

  final List<int> ancestorLevels;
  final bool continues;
  final int depth;
  final double indentWidth;
  final double lineOffset;
  final double horizontalOffset;
  final double Function()? offsetBuilder;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final offset = offsetBuilder?.call() ?? horizontalOffset;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final level in ancestorLevels) {
      final x = lineOffset + level * indentWidth - offset;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    if (continues) {
      final x = lineOffset + depth * indentWidth - offset;
      canvas.drawLine(
        Offset(x, size.height / 2),
        Offset(x, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TreeIndentGuidePainter oldDelegate) =>
      !listEquals(oldDelegate.ancestorLevels, ancestorLevels) ||
      oldDelegate.continues != continues ||
      oldDelegate.depth != depth ||
      oldDelegate.indentWidth != indentWidth ||
      oldDelegate.lineOffset != lineOffset ||
      oldDelegate.offsetBuilder != offsetBuilder ||
      (offsetBuilder == null &&
          oldDelegate.horizontalOffset != horizontalOffset) ||
      oldDelegate.color != color;
}
