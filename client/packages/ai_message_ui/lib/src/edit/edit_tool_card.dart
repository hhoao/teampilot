import 'dart:math' as math;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';

import '../markdown/compiled_markdown_chrome.dart';
import 'package:tp_markdown/tp_markdown.dart';
import '../parts/collapsible_body.dart';
import '../parts/expandable_tool_card.dart';
import '../parts/fade_expand_body.dart';
import '../parts/tool_status_icon.dart';
import '../selection_dead_zone.dart';
import '../strings.dart';
import '../theme.dart';
import '../tool_file_actions.dart';
import 'edit_line_highlighter.dart';

/// Picks up to [cap] lines for collapsed preview, preferring add/remove rows.
///
/// Collapsed edit cards mount **only** this preview (on-demand); full hunk
/// lines mount after expand — unlike user bubbles which always clip full text.
List<AiEditLine> previewEditHunkLines(
  List<AiEditLine> lines, {
  int cap = kAiToolCardPreviewLines,
}) {
  if (lines.length <= cap) return lines;

  bool isChange(AiEditLine line) =>
      line.kind == AiEditLineKind.add || line.kind == AiEditLineKind.remove;

  final head = lines.take(cap);
  if (head.any(isChange)) {
    return head.toList(growable: false);
  }

  final changeIndex = lines.indexWhere(isChange);
  if (changeIndex < 0) {
    return head.toList(growable: false);
  }

  var start = math.max(0, changeIndex - 1);
  if (start + cap > lines.length) {
    start = math.max(0, lines.length - cap);
  }
  return lines.sublist(start, start + cap);
}

/// Cursor-style edit tool card: header + inline mini/full diff.
///
/// A tool call may report several files; [hunks] holds one entry per file and
/// the header aggregates their counts. A single-file edit renders exactly as
/// before (no per-file sub-header).
class EditToolCard extends StatelessWidget {
  const EditToolCard({
    required this.part,
    required this.hunks,
    required this.actions,
    required this.triggerColor,
    required this.markdown,
    required this.dense,
    required this.open,
    required this.onToggle,
    super.key,
  });

  final AiToolCallPart part;
  final List<AiEditHunk> hunks;
  final AiToolFileActions actions;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aiTheme = AiMessageTheme.of(context);
    final panelColor = aiTheme.resolveToolPanel(scheme);
    final single = hunks.length == 1;
    final basename = single
        ? _pathBasename(hunks.first.path)
        : _multiFileTitle(hunks);
    final openTarget = single ? _openFileTarget(hunks.first) : null;
    // Edit taps prefer the host's "open changes" handler; the plain file
    // opener stays the fallback when no changes handler is wired.
    final onOpenFile = actions.onOpenEditFile ?? actions.onOpenFile;
    final triggerStyle = markdown.toolTrigger(triggerColor);
    final activityLabel = AiMessageStrings.of(context).toolActivityLabel(
      part.category == AiToolCallCategory.write
          ? AiToolCallCategory.write
          : AiToolCallCategory.edit,
      running: aiToolCallIsRunning(context, part),
    );
    final openTargetStyle = markdown.toolFileLink(triggerStyle, triggerColor);

    final titleWidget = Text(
      basename,
      style: onOpenFile != null ? openTargetStyle : triggerStyle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    Widget title = titleWidget;
    if (onOpenFile != null && openTarget != null) {
      title = Semantics(
        link: true,
        label: basename,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => onOpenFile(openTarget),
            behavior: HitTestBehavior.opaque,
            child: titleWidget,
          ),
        ),
      );
    }

    var addedCount = 0;
    var removedCount = 0;
    for (final hunk in hunks) {
      addedCount += hunk.addedCount;
      removedCount += hunk.removedCount;
    }
    final badges = <Widget>[
      if (addedCount > 0)
        _EditBadge(
          label: '+$addedCount',
          color: scheme.primary,
          style: markdown.toolTrigger(scheme.primary),
        ),
      if (removedCount > 0)
        _EditBadge(
          label: '-$removedCount',
          color: scheme.error,
          style: markdown.toolTrigger(scheme.error),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectionContainer.disabled(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: dense ? 4 : 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AiToolStatusIcon(part: part, color: triggerColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        '$activityLabel ',
                        style: markdown.toolNameEmphasis(triggerStyle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Flexible(child: title),
                    ],
                  ),
                ),
                ...badges,
                const SizedBox(width: 4),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onToggle,
                    child: _EditExpandChevron(open: open, color: triggerColor),
                  ),
                ),
              ],
            ),
          ),
        ),
        // Collapsed mounts nothing but the header; the diff appears only after
        // the user expands. Full hunk stays mounted during the close animation.
        AiCollapsibleBody(
          open: open,
          child: single
              ? _EditDiffPanel(
                  hunk: hunks.first,
                  lines: hunks.first.lines,
                  panelColor: panelColor,
                  radius: aiTheme.panelRadius,
                  markdown: markdown,
                  highlighter: actions.lineHighlighter,
                  onToggle: onToggle,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < hunks.length; i++)
                      _EditFileSection(
                        hunk: hunks[i],
                        actions: actions,
                        triggerColor: triggerColor,
                        panelColor: panelColor,
                        radius: aiTheme.panelRadius,
                        markdown: markdown,
                        highlighter: actions.lineHighlighter,
                        onToggle: onToggle,
                        topSpacing: i == 0 ? 0 : 8,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// One file's sub-header + diff, used when a tool call edited several files.
class _EditFileSection extends StatelessWidget {
  const _EditFileSection({
    required this.hunk,
    required this.actions,
    required this.triggerColor,
    required this.panelColor,
    required this.radius,
    required this.markdown,
    required this.highlighter,
    required this.onToggle,
    required this.topSpacing,
  });

  final AiEditHunk hunk;
  final AiToolFileActions actions;
  final Color triggerColor;
  final Color panelColor;
  final double radius;
  final MarkdownTokens markdown;
  final AiEditLineHighlighter highlighter;
  final VoidCallback onToggle;
  final double topSpacing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final basename = _pathBasename(hunk.path);
    final openTarget = _openFileTarget(hunk);
    final onOpenFile = actions.onOpenEditFile ?? actions.onOpenFile;
    final triggerStyle = markdown.toolTrigger(triggerColor);

    Widget title = Text(
      basename,
      style: onOpenFile != null
          ? markdown.toolFileLink(triggerStyle, triggerColor)
          : triggerStyle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (onOpenFile != null && openTarget != null) {
      title = Semantics(
        link: true,
        label: basename,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => onOpenFile(openTarget),
            behavior: HitTestBehavior.opaque,
            child: title,
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: topSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  Expanded(child: title),
                  if (hunk.addedCount > 0)
                    _EditBadge(
                      label: '+${hunk.addedCount}',
                      color: scheme.primary,
                      style: markdown.toolTrigger(scheme.primary),
                    ),
                  if (hunk.removedCount > 0)
                    _EditBadge(
                      label: '-${hunk.removedCount}',
                      color: scheme.error,
                      style: markdown.toolTrigger(scheme.error),
                    ),
                ],
              ),
            ),
          ),
          _EditDiffPanel(
            hunk: hunk,
            lines: hunk.lines,
            panelColor: panelColor,
            radius: radius,
            markdown: markdown,
            highlighter: highlighter,
            onToggle: onToggle,
          ),
        ],
      ),
    );
  }
}

class _EditDiffPanel extends StatelessWidget {
  const _EditDiffPanel({
    required this.hunk,
    required this.lines,
    required this.panelColor,
    required this.radius,
    required this.markdown,
    required this.highlighter,
    required this.onToggle,
  });

  final AiEditHunk hunk;
  final List<AiEditLine> lines;
  final Color panelColor;
  final double radius;
  final MarkdownTokens markdown;
  final AiEditLineHighlighter highlighter;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mono = markdown.codeBlock;

    Widget lineList = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          _EditDiffLine(
            path: hunk.path,
            line: line,
            mono: mono,
            scheme: scheme,
            highlighter: highlighter,
            allowWrap: true,
          ),
      ],
    );

    lineList = AiFadeExpandBody(
      open: true,
      onToggle: onToggle,
      fadeColor: panelColor,
      child: lineList,
    );

    // Single clipped surface: line tint fills to the rounded edge (no inset
    // frame from outer padding).
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(color: panelColor, child: lineList),
    );
  }
}

class _EditDiffLine extends StatelessWidget {
  const _EditDiffLine({
    required this.path,
    required this.line,
    required this.mono,
    required this.scheme,
    required this.highlighter,
    required this.allowWrap,
  });

  final String path;
  final AiEditLine line;
  final TextStyle mono;
  final ColorScheme scheme;
  final AiEditLineHighlighter highlighter;
  final bool allowWrap;

  @override
  Widget build(BuildContext context) {
    final bg = switch (line.kind) {
      AiEditLineKind.add => scheme.primary.withValues(alpha: 0.12),
      AiEditLineKind.remove => scheme.error.withValues(alpha: 0.12),
      AiEditLineKind.context => Colors.transparent,
    };
    final fg = switch (line.kind) {
      AiEditLineKind.context => scheme.onSurface.withValues(alpha: 0.55),
      _ => scheme.onSurface.withValues(alpha: 0.9),
    };
    final prefix = switch (line.kind) {
      AiEditLineKind.add => '+',
      AiEditLineKind.remove => '-',
      AiEditLineKind.context => ' ',
    };
    final baseStyle = mono.copyWith(color: fg);
    InlineSpan content;
    try {
      content = highlighter.highlight(
        path: path,
        text: line.text,
        kind: line.kind,
        baseStyle: baseStyle,
      );
    } on Object {
      content = TextSpan(text: line.text, style: baseStyle);
    }

    final gutter = line.lineNumber == null
        ? const SizedBox(width: 36)
        : SizedBox(
            width: 36,
            child: Text(
              '${line.lineNumber}',
              style: mono.copyWith(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              textAlign: TextAlign.right,
            ),
          );

    final row = DecoratedBox(
      decoration: BoxDecoration(color: bg),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1, horizontal: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectionDeadZone(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  gutter,
                  Text(
                    prefix,
                    style: mono.copyWith(
                      color: switch (line.kind) {
                        AiEditLineKind.add => scheme.primary,
                        AiEditLineKind.remove => scheme.error,
                        AiEditLineKind.context => scheme.onSurfaceVariant,
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
            Expanded(
              child: Text.rich(
                content,
                maxLines: allowWrap ? null : 1,
                overflow: allowWrap ? null : TextOverflow.ellipsis,
                softWrap: allowWrap,
                style: baseStyle,
              ),
            ),
          ],
        ),
      ),
    );

    return row;
  }
}

class _EditBadge extends StatelessWidget {
  const _EditBadge({
    required this.label,
    required this.color,
    required this.style,
  });

  final String label;
  final Color color;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: Text(label, style: style),
        ),
      ),
    );
  }
}

class _EditExpandChevron extends StatelessWidget {
  const _EditExpandChevron({required this.open, required this.color});

  final bool open;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Transform.rotate(
        angle: open ? 0 : -math.pi / 2,
        child: Icon(Icons.expand_more, size: 16, color: color),
      ),
    );
  }
}

String _pathBasename(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final last = slash > backslash ? slash : backslash;
  if (last >= 0) return path.substring(last + 1);
  return path;
}

/// Header label for a multi-file edit: up to three basenames, then `+N`.
String _multiFileTitle(List<AiEditHunk> hunks) {
  const shown = 3;
  final names = [
    for (var i = 0; i < hunks.length && i < shown; i++)
      _pathBasename(hunks[i].path),
  ];
  final rest = hunks.length - names.length;
  return rest > 0 ? '${names.join(', ')} +$rest' : names.join(', ');
}

AiToolFileTarget? _openFileTarget(AiEditHunk hunk) {
  int? firstNumbered;
  int? lastNumbered;
  for (final line in hunk.lines) {
    final n = line.lineNumber;
    if (n == null) continue;
    firstNumbered ??= n;
    lastNumbered = n;
  }
  return AiToolFileTarget(
    path: hunk.path,
    startLine: hunk.startLine ?? firstNumbered,
    endLine: lastNumbered,
  );
}
