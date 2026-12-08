import 'package:material_ui/material_ui.dart';

/// Passes a bounded scrollable's unconsumed drag delta to the scrollable that
/// contains it.
///
/// A nested body (an expanded tool card, a long text block) caps its own
/// height and scrolls internally. When it reaches its top or bottom edge, a
/// continued drag would otherwise be swallowed by the inner view, trapping the
/// gesture and leaving the outer chat unable to move. Forwarding the overscroll
/// keeps the outer thread scrolling so the card's header/collapse control can
/// be brought back into view.
///
/// Mouse wheel and trackpad two-finger scroll already chain at the edge through
/// [PointerScrollEvent]; this covers the drag/pan path (touch, pen, tap-drag).
class AiScrollChainPhysics extends ClampingScrollPhysics {
  const AiScrollChainPhysics({required this.outerPosition, super.parent});

  /// Scroll position of the scrollable that contains the nested one.
  ///
  /// Null when the body is not inside a scrollable (standalone previews, tests);
  /// the physics then behaves like plain [ClampingScrollPhysics].
  final ScrollPosition? outerPosition;

  @override
  AiScrollChainPhysics applyTo(ScrollPhysics? ancestor) {
    return AiScrollChainPhysics(
      outerPosition: outerPosition,
      parent: buildParent(ancestor),
    );
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final overscroll = super.applyBoundaryConditions(position, value);
    final outer = outerPosition;
    if (overscroll != 0 && outer != null && outer != position) {
      outer.pointerScroll(overscroll);
    }
    return overscroll;
  }
}
