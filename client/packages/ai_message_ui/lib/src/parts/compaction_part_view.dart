import 'package:ai_message_core/ai_message_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../markdown/compiled_markdown_chrome.dart';
import '../strings.dart';
import '../theme.dart';
import 'collapsible_body.dart';
import 'text_part_view.dart';

/// Collapsible context-compaction divider.
///
/// Mirrors Zed's compaction row: a divider with a status label, collapsed by
/// default, expanding to the retained summary the agent kept in context.
class AiCompactionPartView extends StatefulWidget {
  const AiCompactionPartView({required this.part, super.key});

  final AiCompactionPart part;

  @override
  State<AiCompactionPartView> createState() => _AiCompactionPartViewState();
}

class _AiCompactionPartViewState extends State<AiCompactionPartView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final aiTheme = AiMessageTheme.of(context);
    final strings = AiMessageStrings.of(context);
    final markdown = aiTheme.markdown;
    final triggerColor = aiTheme.resolveToolTrigger(scheme);

    final part = widget.part;
    final summary = part.summary.trim();
    final error = part.error?.trim() ?? '';
    final hasDetails = summary.isNotEmpty || error.isNotEmpty;
    final running = part.isInProgress;
    final label = strings.compactionLabel(part.status);

    return Padding(
      padding: EdgeInsets.only(bottom: aiTheme.partSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectionContainer.disabled(
            child: Semantics(
              button: hasDetails,
              expanded: _open,
              label: label,
              child: MouseRegion(
                cursor: hasDetails
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  onTap: hasDetails ? _toggle : null,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Divider(
                            height: 1,
                            color: scheme.outlineVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.compress, size: 14, color: triggerColor),
                        const SizedBox(width: 6),
                        Text(label, style: markdown.toolTrigger(triggerColor)),
                        if (running) ...[
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: Center(
                              child: TpIndeterminateSpinner(
                                size: 12,
                                strokeWidth: 1.5,
                                symmetricGap: tpHollowLoaderGap,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                        if (hasDetails) ...[
                          const SizedBox(width: 4),
                          Icon(
                            _open ? Icons.expand_less : Icons.expand_more,
                            size: 16,
                            color: triggerColor,
                          ),
                        ],
                        const SizedBox(width: 8),
                        Expanded(
                          child: Divider(
                            height: 1,
                            color: scheme.outlineVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          AiCollapsibleBody(
            open: _open && hasDetails,
            alignment: Alignment.topLeft,
            child: Container(
              margin: const EdgeInsets.only(top: 4, bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: aiTheme.mutedSurface ?? scheme.surfaceContainerLow,
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(aiTheme.panelRadius),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (summary.isNotEmpty)
                    DefaultTextStyle.merge(
                      style: markdown.reasoningBody(scheme.onSurfaceVariant),
                      child: AiTextPartView(text: summary),
                    ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: summary.isEmpty ? 0 : 8),
                      child: Text(
                        error,
                        style: markdown
                            .reasoningBody(scheme.error)
                            .copyWith(color: scheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _toggle() => setState(() => _open = !_open);
}
