import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:re_editor/re_editor.dart';

import '../../services/diff/diff_decoration_mapper.dart';

/// Gutter for the unified diff: a right-aligned old-side number column, a
/// right-aligned new-side number column, and a sign column (`+` / `-`).
///
/// Mirrors `DefaultCodeLineNumber`'s render object, but paints three columns
/// and, for a collapsed-run placeholder line, a `⋯` that expands the region on
/// tap. Assumes `wordWrap: false` (one visual line per code line), which both
/// diff views use.
class UnifiedDiffGutter extends LeafRenderObjectWidget {
  const UnifiedDiffGutter({
    required this.controller,
    required this.notifier,
    required this.lines,
    required this.textStyle,
    required this.focusedTextStyle,
    required this.addColor,
    required this.removeColor,
    this.onExpandFold,
    super.key,
  });

  final CodeLineEditingController controller;
  final CodeIndicatorValueNotifier notifier;
  final List<UnifiedLineMeta> lines;
  final TextStyle textStyle;
  final TextStyle focusedTextStyle;
  final Color addColor;
  final Color removeColor;

  /// Called with the fold-region index when a placeholder line is tapped.
  final ValueChanged<int>? onExpandFold;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      UnifiedDiffGutterRenderObject(
        controller: controller,
        notifier: notifier,
        lines: lines,
        textStyle: textStyle,
        focusedTextStyle: focusedTextStyle,
        addColor: addColor,
        removeColor: removeColor,
        onExpandFold: onExpandFold,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant UnifiedDiffGutterRenderObject renderObject,
  ) {
    renderObject
      ..controller = controller
      ..notifier = notifier
      ..lines = lines
      ..textStyle = textStyle
      ..focusedTextStyle = focusedTextStyle
      ..addColor = addColor
      ..removeColor = removeColor
      ..onExpandFold = onExpandFold;
  }
}

class UnifiedDiffGutterRenderObject extends RenderBox {
  UnifiedDiffGutterRenderObject({
    required CodeLineEditingController controller,
    required CodeIndicatorValueNotifier notifier,
    required List<UnifiedLineMeta> lines,
    required TextStyle textStyle,
    required TextStyle focusedTextStyle,
    required Color addColor,
    required Color removeColor,
    ValueChanged<int>? onExpandFold,
  }) : _controller = controller,
       _notifier = notifier,
       _lines = lines,
       _textStyle = textStyle,
       _focusedTextStyle = focusedTextStyle,
       _addColor = addColor,
       _removeColor = removeColor,
       _onExpandFold = onExpandFold;

  static const double _columnGap = 7;
  static const double _signGap = 5;
  static const int _minDigits = 2;
  static const String _foldGlyph = '⋯';

  CodeLineEditingController _controller;
  CodeIndicatorValueNotifier _notifier;
  List<UnifiedLineMeta> _lines;
  TextStyle _textStyle;
  TextStyle _focusedTextStyle;
  Color _addColor;
  Color _removeColor;
  ValueChanged<int>? _onExpandFold;

  final TextPainter _painter = TextPainter(textDirection: TextDirection.ltr);

  double _oldWidth = 0;
  double _newWidth = 0;
  double _signWidth = 0;

  set controller(CodeLineEditingController value) {
    if (_controller == value) return;
    if (attached) _controller.removeListener(_onContentChanged);
    _controller = value;
    if (attached) _controller.addListener(_onContentChanged);
    _onContentChanged();
  }

  set notifier(CodeIndicatorValueNotifier value) {
    if (_notifier == value) return;
    if (attached) _notifier.removeListener(markNeedsPaint);
    _notifier = value;
    if (attached) _notifier.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  set lines(List<UnifiedLineMeta> value) {
    if (identical(_lines, value)) return;
    _lines = value;
    markNeedsLayout();
  }

  set textStyle(TextStyle value) {
    if (_textStyle == value) return;
    _textStyle = value;
    markNeedsLayout();
  }

  set focusedTextStyle(TextStyle value) {
    if (_focusedTextStyle == value) return;
    _focusedTextStyle = value;
    markNeedsLayout();
  }

  set addColor(Color value) {
    if (_addColor == value) return;
    _addColor = value;
    markNeedsPaint();
  }

  set removeColor(Color value) {
    if (_removeColor == value) return;
    _removeColor = value;
    markNeedsPaint();
  }

  set onExpandFold(ValueChanged<int>? value) => _onExpandFold = value;

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) {
      final paragraph = _paragraphAt(globalToLocal(event.position));
      if (paragraph != null) {
        final meta = _metaAt(paragraph.index);
        if (meta != null && meta.isFold) {
          _onExpandFold?.call(meta.foldRegion!);
        } else {
          _controller.selectLine(paragraph.index);
        }
      }
    }
    super.handleEvent(event, entry);
  }

  @override
  void attach(covariant PipelineOwner owner) {
    _controller.addListener(_onContentChanged);
    _notifier.addListener(markNeedsPaint);
    super.attach(owner);
  }

  @override
  void detach() {
    _controller.removeListener(_onContentChanged);
    _notifier.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    assert(
      constraints.maxHeight > 0 && constraints.maxHeight != double.infinity,
      'UnifiedDiffGutter should have an explicit height.',
    );
    _measureColumns();
    size = Size(
      _oldWidth + _columnGap + _newWidth + _signGap + _signWidth,
      constraints.maxHeight,
    );
  }

  void _measureColumns() {
    var maxOld = 0;
    var maxNew = 0;
    for (final line in _lines) {
      final old = line.oldLineNo;
      if (old != null && old > maxOld) maxOld = old;
      final current = line.newLineNo;
      if (current != null && current > maxNew) maxNew = current;
    }
    _oldWidth = _measureText('0' * math.max(_minDigits, '$maxOld'.length));
    _newWidth = _measureText('0' * math.max(_minDigits, '$maxNew'.length));
    _signWidth = math.max(_measureText('+'), _measureText(_foldGlyph));
  }

  double _measureText(String text) {
    _painter.text = TextSpan(text: text, style: _textStyle);
    _painter.layout();
    return _painter.width;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final value = _notifier.value;
    if (value == null || value.paragraphs.isEmpty) return;
    final canvas = context.canvas;
    canvas.save();
    canvas.clipRect(offset & size);

    var lineIndex = _controller.index2lineIndex(value.paragraphs.first.index);
    for (final paragraph in value.paragraphs) {
      final meta = _metaAt(lineIndex);
      final dy = offset.dy + paragraph.offset.dy;
      if (meta != null) {
        if (meta.isFold) {
          _paintAt(canvas, _foldGlyph, offset.dx + size.width - _signWidth, dy,
              _textStyle);
        } else {
          final style = paragraph.index == value.focusedIndex
              ? _focusedTextStyle
              : _textStyle;
          final old = meta.oldLineNo;
          if (old != null) {
            _paintRight(canvas, '$old', offset.dx + _oldWidth, dy, style);
          }
          final current = meta.newLineNo;
          if (current != null) {
            _paintRight(
              canvas,
              '$current',
              offset.dx + _oldWidth + _columnGap + _newWidth,
              dy,
              style,
            );
          }
          if (meta.sign.isNotEmpty) {
            _paintAt(
              canvas,
              meta.sign,
              offset.dx + _oldWidth + _columnGap + _newWidth + _signGap,
              dy,
              style.copyWith(
                color: meta.sign == '+' ? _addColor : _removeColor,
              ),
            );
          }
        }
      }
      lineIndex += _controller.codeLines[paragraph.index].lineCount;
    }
    canvas.restore();
  }

  void _paintAt(
    Canvas canvas,
    String text,
    double dx,
    double dy,
    TextStyle style,
  ) {
    _painter.text = TextSpan(text: text, style: style);
    _painter.layout();
    _painter.paint(canvas, Offset(dx, dy));
  }

  void _paintRight(
    Canvas canvas,
    String text,
    double right,
    double dy,
    TextStyle style,
  ) {
    _painter.text = TextSpan(text: text, style: style);
    _painter.layout();
    _painter.paint(canvas, Offset(right - _painter.width, dy));
  }

  UnifiedLineMeta? _metaAt(int lineIndex) =>
      lineIndex >= 0 && lineIndex < _lines.length ? _lines[lineIndex] : null;

  CodeLineRenderParagraph? _paragraphAt(Offset position) {
    final paragraphs = _notifier.value?.paragraphs;
    if (paragraphs == null) return null;
    for (final paragraph in paragraphs) {
      if (position.dy > paragraph.top && position.dy < paragraph.bottom) {
        return paragraph;
      }
    }
    return null;
  }

  void _onContentChanged() {
    if (!attached) return;
    // Column widths come from [lines]; the controller only drives the focused
    // line highlight, so a repaint is enough.
    markNeedsPaint();
  }
}
