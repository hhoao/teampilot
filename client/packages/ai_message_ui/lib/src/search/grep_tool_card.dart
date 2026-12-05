import 'dart:convert';
import 'dart:math' as math;

import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';

import '../markdown/compiled_markdown_chrome.dart';
import 'package:tp_markdown/tp_markdown.dart';
import '../parts/collapsible_body.dart';
import '../parts/expandable_tool_card.dart';
import '../parts/fade_expand_body.dart';
import '../parts/tool_status_icon.dart';
import '../strings.dart';
import '../theme.dart';

/// Canonical `grep` call the shared search card can draw.
class GrepToolTarget {
  const GrepToolTarget({required this.pattern});

  final String pattern;
}

/// Agents map their own grep payload onto tool name `grep` and `pattern`.
GrepToolTarget? resolveGrepToolTarget(AiToolCallPart part) {
  if (part.toolName.trim().toLowerCase() != 'grep') return null;
  final pattern = part.args?['pattern'];
  if (pattern is! String || pattern.trim().isEmpty) return null;
  return GrepToolTarget(pattern: pattern);
}

/// Input object shown under「输入」. `variant` is an agent identity, not input.
Map<String, Object?> grepInputArgs(Map<String, Object?>? args) {
  if (args == null || args.isEmpty) return const {};
  return {
    for (final entry in args.entries)
      if (entry.key != 'variant') entry.key: entry.value,
  };
}

/// Response text shown under「响应」.
///
/// Grok stores ripgrep output as `result.stdout` byte values. Those bytes
/// become text. A plain string result is kept. Anything else is pretty JSON.
String? grepResponseText(Object? result) {
  if (result == null) return null;
  if (result is String) return result.trim().isEmpty ? null : result;
  if (result is Map) {
    final stdout = _stdoutText(result['stdout']);
    if (stdout != null && stdout.trim().isNotEmpty) return stdout;
    final text = result['text'];
    if (text is String && text.trim().isNotEmpty) return text;
    if (result.isEmpty) return null;
    return _prettyJson(result);
  }
  return _prettyJson(result);
}

String? _stdoutText(Object? stdout) {
  if (stdout is String) return stdout;
  if (stdout is! List || stdout.isEmpty) return null;
  final bytes = <int>[];
  for (final item in stdout) {
    if (item is! int) return null;
    bytes.add(item);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String _prettyJson(Object? value) {
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } on Object {
    return '$value';
  }
}

class GrepToolCardHost extends StatelessWidget {
  const GrepToolCardHost({
    required this.part,
    required this.grep,
    required this.triggerColor,
    required this.markdown,
    required this.dense,
    required this.open,
    required this.onToggle,
    super.key,
  });

  final AiToolCallPart part;
  final GrepToolTarget grep;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return AiExpandableToolCard(
      open: open,
      onToggle: onToggle,
      child: GrepToolCard(
        part: part,
        grep: grep,
        triggerColor: triggerColor,
        markdown: markdown,
        dense: dense,
        open: open,
        onToggle: onToggle,
      ),
    );
  }
}

class GrepToolCard extends StatelessWidget {
  const GrepToolCard({
    required this.part,
    required this.grep,
    required this.triggerColor,
    required this.markdown,
    required this.dense,
    required this.open,
    required this.onToggle,
    super.key,
  });

  final AiToolCallPart part;
  final GrepToolTarget grep;
  final Color triggerColor;
  final MarkdownTokens markdown;
  final bool dense;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aiTheme = AiMessageTheme.of(context);
    final strings = AiMessageStrings.of(context);
    final triggerStyle = markdown.toolTrigger(
      triggerColor,
      cancelled: part.isCancelled,
    );
    final label = part.isCancelled
        ? strings.cancelledTool
        : aiToolCallIsRunning(context, part)
        ? strings.searchContentRunning
        : strings.searchContent;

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
                  child: Text.rich(
                    TextSpan(
                      style: triggerStyle,
                      children: [
                        TextSpan(
                          text: label,
                          style: markdown.toolNameEmphasis(triggerStyle),
                        ),
                        TextSpan(text: '  ${grep.pattern}'),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                _GrepExpandChevron(open: open, color: triggerColor),
              ],
            ),
          ),
        ),
        AiCollapsibleBody(
          open: open,
          child: _GrepDetailBody(
            part: part,
            panelColor: aiTheme.resolveToolPanel(scheme),
            radius: aiTheme.panelRadius,
            markdown: markdown,
            strings: strings,
            onToggle: onToggle,
          ),
        ),
      ],
    );
  }
}

class _GrepDetailBody extends StatelessWidget {
  const _GrepDetailBody({
    required this.part,
    required this.panelColor,
    required this.radius,
    required this.markdown,
    required this.strings,
    required this.onToggle,
  });

  final AiToolCallPart part;
  final Color panelColor;
  final double radius;
  final MarkdownTokens markdown;
  final AiMessageStrings strings;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mono = markdown.codeBlock;
    final headerStyle = markdown
        .toolTrigger(scheme.onSurfaceVariant)
        .copyWith(fontSize: 12, fontWeight: FontWeight.w500);
    final input = capToolPanelText(_prettyJson(grepInputArgs(part.args)));
    final response = grepResponseText(part.result);
    final responseText = response == null ? null : capToolPanelText(response);
    final responseColor = part.isError
        ? scheme.error
        : scheme.onSurface.withValues(alpha: 0.72);

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: ColoredBox(
        color: panelColor,
        child: AiFadeExpandBody(
          open: true,
          onToggle: onToggle,
          fadeColor: panelColor,
          contentPadding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(strings.toolInput, style: headerStyle),
              const SizedBox(height: 6),
              Text(
                input,
                style: mono.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.9),
                  height: 1.45,
                ),
              ),
              if (responseText != null) ...[
                const SizedBox(height: 12),
                Text(strings.toolResponse, style: headerStyle),
                const SizedBox(height: 6),
                Text(
                  responseText,
                  style: mono.copyWith(color: responseColor, height: 1.45),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GrepExpandChevron extends StatelessWidget {
  const _GrepExpandChevron({required this.open, required this.color});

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
