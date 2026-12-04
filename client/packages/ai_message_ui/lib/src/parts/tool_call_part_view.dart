import 'dart:convert';
import 'dart:math' as math;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';

import '../edit/edit_tool_card.dart';
import '../search/grep_tool_card.dart';
import '../shell/shell_tool_card.dart';
import '../special_tool_actions.dart';
import '../tool_chrome/ask_user_question_bubble.dart';
import '../tool_chrome/task_tool_card.dart';
import '../tool_chrome/workflow_card.dart';
import '../tool_call_bubble_scope.dart';
import '../markdown/compiled_markdown_chrome.dart';
import 'package:tp_markdown/tp_markdown.dart';
import 'expandable_tool_card.dart';
import '../strings.dart';
import '../theme.dart';
import '../tool_file_actions.dart';
import '../tool_subagent_actions.dart';
import 'collapsible_body.dart';
import 'tool_status_icon.dart';

/// Collapsible tool row aligned with assistant-ui ToolFallback.
class AiToolCallPartView extends StatefulWidget {
  const AiToolCallPartView({
    required this.part,
    this.dense = false,
    this.initiallyExpanded = false,
    super.key,
  });

  final AiToolCallPart part;
  final bool dense;
  final bool initiallyExpanded;

  @override
  State<AiToolCallPartView> createState() => _AiToolCallPartViewState();
}

class _AiToolCallPartViewState extends State<AiToolCallPartView> {
  late bool _open = widget.initiallyExpanded;

  void _toggleExpanded() => setState(() => _open = !_open);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final aiTheme = AiMessageTheme.of(context);
    final strings = AiMessageStrings.of(context);
    final markdown = aiTheme.markdown;
    final triggerColor = aiTheme.resolveToolTrigger(scheme);
    final part = widget.part;
    final special = AiSpecialToolActions.of(context);
    final task = special.taskResolver.resolve(part);
    if (task != null) {
      return SelectionContainer.disabled(child: AiTaskToolCard(target: task));
    }
    final askUser = special.askUserResolver.resolve(part);
    if (askUser != null) {
      return SelectionContainer.disabled(
        child: AiAskUserQuestionBubble(target: askUser),
      );
    }
    final workflow = special.workflowResolver.resolve(part);
    if (workflow != null) {
      return SelectionContainer.disabled(
        child: AiWorkflowCard(target: workflow),
      );
    }
    final bubble = AiToolCallBubbleScope.maybeOf(
      context,
    )?.builders[part.toolName.toLowerCase()];
    final custom = bubble?.call(context, part);
    if (custom != null) {
      return SelectionContainer.disabled(child: custom);
    }
    final cancelled = part.isCancelled;
    final bottom = widget.dense ? 2.0 : aiTheme.partSpacing;
    final fileActions = AiToolFileActions.of(context);
    final subagentActions = AiToolSubagentActions.of(context);
    final onOpenSubagent = subagentActions.onOpenSubagent;
    final hasSubagentSession =
        part.subagentSessionId?.trim().isNotEmpty ?? false;
    final namedSubagent =
        subagentActions.isSubagentTool?.call(part.toolName) ??
        AiToolSubagentActions.defaultSubagentToolNames.contains(
          part.toolName.trim().toLowerCase(),
        );
    final isSub =
        (hasSubagentSession || namedSubagent) && onOpenSubagent != null;
    final useSubagentChrome = isSub;
    final shellTarget = useSubagentChrome
        ? null
        : fileActions.shellResolver.resolve(part);
    final editTarget = useSubagentChrome || shellTarget != null
        ? null
        : fileActions.editResolver.resolve(part);
    final grepTarget =
        useSubagentChrome || shellTarget != null || editTarget != null
        ? null
        : resolveGrepToolTarget(part);
    final target =
        useSubagentChrome ||
            shellTarget != null ||
            editTarget != null ||
            grepTarget != null
        ? null
        : fileActions.fileResolver.resolve(part);

    final card = Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (useSubagentChrome)
            SelectionContainer.disabled(
              child: _SubagentToolTrigger(
                part: part,
                cancelled: cancelled,
                triggerColor: triggerColor,
                markdown: markdown,
                onOpenSubagent: onOpenSubagent,
                dense: widget.dense,
                open: _open,
                onToggle: _toggleExpanded,
              ),
            )
          else if (shellTarget != null)
            ShellToolCardHost(
              part: part,
              shell: shellTarget,
              triggerColor: triggerColor,
              markdown: markdown,
              dense: widget.dense,
              open: _open,
              onToggle: _toggleExpanded,
            )
          else if (editTarget != null)
            EditToolCard(
              part: part,
              hunk: editTarget.hunk,
              actions: fileActions,
              triggerColor: triggerColor,
              markdown: markdown,
              dense: widget.dense,
              open: _open,
              onToggle: _toggleExpanded,
            )
          else if (grepTarget != null)
            GrepToolCardHost(
              part: part,
              grep: grepTarget,
              triggerColor: triggerColor,
              markdown: markdown,
              dense: widget.dense,
              open: _open,
              onToggle: _toggleExpanded,
            )
          else
            SelectionContainer.disabled(
              child: target == null
                  ? _LegacyToolTrigger(
                      part: part,
                      cancelled: cancelled,
                      triggerColor: triggerColor,
                      markdown: markdown,
                      strings: strings,
                      dense: widget.dense,
                      open: _open,
                      onToggle: _toggleExpanded,
                    )
                  : _SummaryToolTrigger(
                      part: part,
                      target: target,
                      cancelled: cancelled,
                      triggerColor: triggerColor,
                      markdown: markdown,
                      actions: fileActions,
                      dense: widget.dense,
                      open: _open,
                      onToggle: _toggleExpanded,
                    ),
            ),
          AiCollapsibleBody(
            open:
                _open &&
                shellTarget == null &&
                editTarget == null &&
                grepTarget == null,
            // Extracted so the args/result strings are only built while the
            // card is open (AiCollapsibleBody does not mount a closed child).
            child: _ToolCallBody(part: part),
          ),
        ],
      ),
    );
    // Isolate each tool card's paint so a growing streaming turn (or a sibling
    // card) does not repaint every other card in the message.
    return RepaintBoundary(child: card);
  }
}

/// Expandable args/result body of a generic tool card.
///
/// Kept as its own widget so [AiCollapsibleBody] only builds it while the card
/// is open. `_argsText` / `_stringify` / `capToolPanelText` walk (and for large
/// payloads JSON-encode) the whole argument/result text; computing them eagerly
/// in the parent meant a collapsed card paid for them on every rebuild even
/// though the body was never mounted. Output is identical once opened.
class _ToolCallBody extends StatelessWidget {
  const _ToolCallBody({required this.part});

  final AiToolCallPart part;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aiTheme = AiMessageTheme.of(context);
    final markdown = aiTheme.markdown;
    final strings = AiMessageStrings.of(context);
    final triggerColor = aiTheme.resolveToolTrigger(scheme);
    final panelColor = aiTheme.resolveToolPanel(scheme);
    final foreground = scheme.onSurface.withValues(alpha: 0.9);
    return Padding(
      padding: const EdgeInsets.only(left: 24, top: 4, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasArgs(part))
            _MutedPre(
              text: capToolPanelText(_argsText(part)),
              color: panelColor,
              radius: aiTheme.panelRadius,
              foreground: foreground,
            ),
          if (part.result != null) ...[
            if (_hasArgs(part)) const SizedBox(height: 8),
            Text(
              '${strings.result}:',
              style: markdown.toolTrigger(triggerColor),
            ),
            const SizedBox(height: 4),
            _MutedPre(
              text: capToolPanelText(_stringify(part.result)),
              color: panelColor,
              radius: aiTheme.panelRadius,
              foreground: part.isError ? scheme.error : foreground,
            ),
          ],
        ],
      ),
    );
  }
}

class _LegacyToolTrigger extends StatelessWidget {
  const _LegacyToolTrigger({
    required this.part,
    required this.cancelled,
    required this.triggerColor,
    required this.markdown,
    required this.strings,
    required this.dense,
    required this.open,
    required this.onToggle,
  });

  final AiToolCallPart part;
  final bool cancelled;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final AiMessageStrings strings;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final activityLabel = strings.toolActivityLabel(
      part.category,
      running: aiToolCallIsRunning(context, part),
    );
    final showToolName =
        part.category == AiToolCallCategory.other ||
        part.category == AiToolCallCategory.mcp;
    return Semantics(
      button: true,
      expanded: open,
      label: cancelled
          ? strings.cancelledTool
          : '$activityLabel${showToolName ? ' ${part.toolName}' : ''}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onToggle,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: dense ? 4 : 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AiToolStatusIcon(part: part, color: triggerColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: markdown.toolTrigger(
                        triggerColor,
                        cancelled: cancelled,
                      ),
                      children: [
                        TextSpan(
                          text: cancelled
                              ? strings.cancelledTool
                              : activityLabel,
                        ),
                        if (!cancelled && showToolName)
                          TextSpan(
                            text: ': ${part.toolName}',
                            style: markdown.toolNameEmphasis(
                              markdown.toolTrigger(
                                triggerColor,
                                cancelled: cancelled,
                              ),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                _ExpandChevron(
                  open: open,
                  color: triggerColor,
                  onTap: onToggle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubagentToolTrigger extends StatelessWidget {
  const _SubagentToolTrigger({
    required this.part,
    required this.cancelled,
    required this.triggerColor,
    required this.markdown,
    required this.onOpenSubagent,
    required this.dense,
    required this.open,
    required this.onToggle,
  });

  final AiToolCallPart part;
  final bool cancelled;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final Future<void> Function(String toolCallId) onOpenSubagent;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final triggerStyle = markdown.toolTrigger(
      triggerColor,
      cancelled: cancelled,
    );
    final activityLabel = AiMessageStrings.of(context).toolActivityLabel(
      AiToolCallCategory.subagent,
      running: aiToolCallIsRunning(context, part),
    );
    final title = subagentTitleFromPart(part);
    final strut = StrutStyle(
      fontSize: triggerStyle.fontSize,
      height: triggerStyle.height,
      fontWeight: triggerStyle.fontWeight,
      forceStrutHeight: true,
      leadingDistribution: TextLeadingDistribution.even,
    );
    final label = title == null || title.isEmpty
        ? activityLabel
        : '$activityLabel $title';
    final labelSpan = title == null || title.isEmpty
        ? TextSpan(text: activityLabel, style: triggerStyle)
        : TextSpan(
            style: triggerStyle,
            children: [
              TextSpan(
                text: activityLabel,
                style: markdown.toolNameEmphasis(triggerStyle),
              ),
              TextSpan(text: ' $title'),
            ],
          );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: dense ? 4 : 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: onToggle,
            behavior: HitTestBehavior.opaque,
            child: AiToolStatusIcon(part: part, color: triggerColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            // Blank trailing space expands; label itself opens the preview.
            child: GestureDetector(
              onTap: onToggle,
              behavior: HitTestBehavior.opaque,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Semantics(
                      button: true,
                      label: label,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => onOpenSubagent(part.toolCallId),
                          behavior: HitTestBehavior.opaque,
                          child: Text.rich(
                            labelSpan,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            strutStyle: strut,
                            textHeightBehavior: const TextHeightBehavior(
                              applyHeightToFirstAscent: false,
                              applyHeightToLastDescent: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Semantics(
            button: true,
            expanded: open,
            child: _ExpandChevron(
              open: open,
              color: triggerColor,
              onTap: onToggle,
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryToolTrigger extends StatelessWidget {
  const _SummaryToolTrigger({
    required this.part,
    required this.target,
    required this.cancelled,
    required this.triggerColor,
    required this.markdown,
    required this.actions,
    required this.dense,
    required this.open,
    required this.onToggle,
  });

  final AiToolCallPart part;
  final AiToolFileTarget target;
  final bool cancelled;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final AiToolFileActions actions;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activityLabel = AiMessageStrings.of(context).toolActivityLabel(
      part.category == AiToolCallCategory.write
          ? AiToolCallCategory.write
          : AiToolCallCategory.read,
      running: aiToolCallIsRunning(context, part),
    );
    final triggerStyle = markdown.toolTrigger(
      triggerColor,
      cancelled: cancelled,
    );
    final mutedStyle = markdown.toolTrigger(
      scheme.onSurfaceVariant,
      cancelled: cancelled,
    );
    // Same muted chrome as Agent titles — not primary/blue link color.
    final openTargetStyle = markdown.toolFileLink(triggerStyle, triggerColor);
    final strut = StrutStyle(
      fontSize: triggerStyle.fontSize,
      height: triggerStyle.height,
      fontWeight: triggerStyle.fontWeight,
      forceStrutHeight: true,
      leadingDistribution: TextLeadingDistribution.even,
    );
    final basename = _pathBasename(target.path);
    final lineLabel = _lineLabel(target);
    final onOpenFile = actions.onOpenFile;
    final fileSemanticsLabel = lineLabel == null
        ? basename
        : '$basename $lineLabel';

    final fileLabelSpans = <InlineSpan>[
      TextSpan(
        text: basename,
        style: onOpenFile != null ? openTargetStyle : triggerStyle,
      ),
      if (lineLabel != null) TextSpan(text: ' $lineLabel', style: mutedStyle),
    ];

    Widget fileLabelWidget = Text.rich(
      TextSpan(style: triggerStyle, children: fileLabelSpans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      strutStyle: strut,
      textHeightBehavior: const TextHeightBehavior(
        applyHeightToFirstAscent: false,
        applyHeightToLastDescent: false,
      ),
    );

    if (onOpenFile != null) {
      fileLabelWidget = Semantics(
        link: true,
        label: fileSemanticsLabel,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => onOpenFile(target),
            behavior: HitTestBehavior.opaque,
            child: fileLabelWidget,
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: dense ? 4 : 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: onToggle,
            behavior: HitTestBehavior.opaque,
            child: AiToolStatusIcon(part: part, color: triggerColor),
          ),
          const SizedBox(width: 8),
          Expanded(
            // Trailing blank expands; basename opens the file when wired.
            child: GestureDetector(
              onTap: onToggle,
              behavior: HitTestBehavior.opaque,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    '$activityLabel ',
                    style: markdown.toolNameEmphasis(triggerStyle),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    strutStyle: strut,
                    textHeightBehavior: const TextHeightBehavior(
                      applyHeightToFirstAscent: false,
                      applyHeightToLastDescent: false,
                    ),
                  ),
                  Flexible(child: fileLabelWidget),
                ],
              ),
            ),
          ),
          Semantics(
            button: true,
            expanded: open,
            child: _ExpandChevron(
              open: open,
              color: triggerColor,
              onTap: onToggle,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandChevron extends StatelessWidget {
  const _ExpandChevron({
    required this.open,
    required this.color,
    required this.onTap,
  });

  final bool open;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Transform.rotate(
          angle: open ? 0 : -math.pi / 2,
          child: Icon(Icons.expand_more, size: 16, color: color),
        ),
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

String? _lineLabel(AiToolFileTarget target) {
  final start = target.startLine;
  if (start == null) return null;
  final end = target.endLine;
  if (end == null || end == start) return 'L$start';
  return 'L$start-$end';
}

bool _hasArgs(AiToolCallPart part) {
  final argsText = part.argsText?.trim();
  if (argsText != null && argsText.isNotEmpty) return true;
  return part.args != null && part.args!.isNotEmpty;
}

String _argsText(AiToolCallPart part) {
  final argsText = part.argsText?.trim();
  if (argsText != null && argsText.isNotEmpty) return argsText;
  return const JsonEncoder.withIndent('  ').convert(part.args);
}

String _stringify(Object? value) {
  if (value == null) return '';
  if (value is String) return value;
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } on Object {
    return value.toString();
  }
}

class _MutedPre extends StatelessWidget {
  const _MutedPre({
    required this.text,
    required this.color,
    required this.radius,
    required this.foreground,
  });

  final String text;
  final Color color;
  final double radius;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          text,
          softWrap: true,
          style: AiMessageTheme.of(
            context,
          ).markdown.codeBlock.copyWith(color: foreground),
        ),
      ),
    );
  }
}
