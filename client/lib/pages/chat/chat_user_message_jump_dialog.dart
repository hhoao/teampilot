import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../theme/app_fonts.dart';
import 'chat_outline.dart';

const double kUserMessageJumpDialogMaxWidth = 720;
const double kUserMessageJumpDialogMaxHeight = 560;

const Key kUserMessageJumpFilterKey = Key('user-message-jump-filter');
const Key kUserMessageJumpListKey = Key('user-message-jump-list');

const double _kRowFontSize = 13;
const double _kRowVerticalPadding = 5;

/// Shows the user-message picker as a top-anchored palette (VSCode quick-open
/// style): a headerless filter row over full-width, single-line mono rows.
/// Returns the chosen entry, or null when the dialog is dismissed.
Future<ChatOutlineEntry?> showUserMessageJumpDialog({
  required BuildContext context,
  required List<ChatOutlineEntry> entries,
  String? initialId,
}) {
  return showTpDialog<ChatOutlineEntry>(
    context: context,
    builder: (_) =>
        _UserMessageJumpDialog(entries: entries, initialId: initialId),
  );
}

class _UserMessageJumpDialog extends StatefulWidget {
  const _UserMessageJumpDialog({required this.entries, this.initialId});

  final List<ChatOutlineEntry> entries;
  final String? initialId;

  @override
  State<_UserMessageJumpDialog> createState() => _UserMessageJumpDialogState();
}

class _UserMessageJumpDialogState extends State<_UserMessageJumpDialog> {
  final _filterController = TextEditingController();
  final _scroll = ScrollController();
  late final String? _selectedId = widget.initialId;

  /// Resolved row height (one mono line + row padding + slack), so the
  /// ListView extent and the initial offset match whatever text scale the
  /// theme applies.
  late double _rowExtent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final style = appMonoTextStyle(context, fontSize: _kRowFontSize);
    final lineHeight =
        (style.fontSize ?? _kRowFontSize) * (style.height ?? 1.35);
    _rowExtent = lineHeight + _kRowVerticalPadding * 2 + 2;
  }

  @override
  void dispose() {
    _filterController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<({int index, ChatOutlineEntry entry})> get _filtered {
    final query = _filterController.text.trim().toLowerCase();
    return [
      for (var i = 0; i < widget.entries.length; i++)
        if (query.isEmpty ||
            widget.entries[i].preview.toLowerCase().contains(query))
          (index: i, entry: widget.entries[i]),
    ];
  }

  void _scrollToSelected() {
    if (!mounted || !_scroll.hasClients) return;
    final index = widget.entries.indexWhere((e) => e.id == _selectedId);
    final position = _scroll.position;
    final target = index < 0
        ? position.maxScrollExtent
        : (index * _rowExtent - 2 * _rowExtent).clamp(
            0.0,
            position.maxScrollExtent,
          );
    _scroll.jumpTo(target);
  }

  void _pick(ChatOutlineEntry entry) {
    Navigator.of(context).pop(entry);
  }

  void _submitFilter() {
    final results = _filtered;
    if (results.isEmpty) return;
    _pick(results.first.entry);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final results = _filtered;
    final viewport = MediaQuery.sizeOf(context);
    final topInset = viewport.height >= 720 ? 72.0 : 24.0;
    return TpDialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.only(
        top: topInset,
        left: 24,
        right: 24,
        bottom: 24,
      ),
      maxWidth: kUserMessageJumpDialogMaxWidth,
      maxHeight: (viewport.height * 0.62).clamp(
        240.0,
        kUserMessageJumpDialogMaxHeight,
      ),
      showBorder: true,
      contentPadding: EdgeInsets.zero,
      backgroundColor: cs.surfaceContainerHigh,
      child: Semantics(
        namesRoute: true,
        label: l10n.chat.userMessageJumpTitle,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: kUserMessageJumpFilterKey,
                      controller: _filterController,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _submitFilter(),
                      style: appMonoTextStyle(
                        context,
                        fontSize: 13.5,
                        color: cs.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: l10n.chat.userMessageJumpFilterHint,
                        hintStyle: appMonoTextStyle(
                          context,
                          fontSize: 13.5,
                          color: cs.onSurfaceVariant,
                        ),
                        filled: false,
                        isDense: true,
                        // The global decoration theme paints a filled outline
                        // pill (including a primary focused border); the
                        // palette header is a flat, borderless line instead.
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        constraints: const BoxConstraints(),
                        contentPadding: const EdgeInsets.symmetric(vertical: 7),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${results.length}',
                    style: appMonoTextStyle(
                      context,
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  TpIconButton(
                    icon: Icons.close,
                    iconSize: 16,
                    compact: true,
                    size: TpIconButton.kCompactSize,
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: cs.outlineVariant.withValues(alpha: 0.5),
            ),
            if (widget.entries.isEmpty)
              _EmptyLabel(l10n.chat.userMessageJumpEmpty)
            else if (results.isEmpty)
              _EmptyLabel(l10n.chat.userMessageJumpNoMatch)
            else
              Flexible(
                child: ListView.builder(
                  key: kUserMessageJumpListKey,
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemExtent: _rowExtent,
                  itemCount: results.length,
                  itemBuilder: (context, i) => _row(context, results[i]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ({int index, ChatOutlineEntry entry}) row) {
    final cs = Theme.of(context).colorScheme;
    final selected = row.entry.id == _selectedId;
    return InkWell(
      onTap: () => _pick(row.entry),
      hoverColor: cs.onSurface.withValues(alpha: 0.045),
      child: Container(
        key: ValueKey('user-message-jump-item-${row.entry.id}'),
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: _kRowVerticalPadding,
        ),
        decoration: selected
            ? BoxDecoration(
                color: cs.primary.withValues(alpha: 0.16),
                border: Border(left: BorderSide(color: cs.primary, width: 2)),
              )
            : null,
        child: Row(
          children: [
            Expanded(
              child: Text(
                row.entry.preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: appMonoTextStyle(
                  context,
                  fontSize: _kRowFontSize,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '#${row.index + 1}',
              style: appMonoTextStyle(
                context,
                fontSize: 12,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLabel extends StatelessWidget {
  const _EmptyLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: Text(
          label,
          style: appMonoTextStyle(
            context,
            fontSize: 13,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
