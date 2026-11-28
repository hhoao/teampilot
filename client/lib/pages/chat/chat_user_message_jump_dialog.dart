import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'chat_outline.dart';

const double kUserMessageJumpDialogMaxWidth = 520;
const double kUserMessageJumpDialogMaxHeight = 620;

const Key kUserMessageJumpFilterKey = Key('user-message-jump-filter');
const Key kUserMessageJumpListKey = Key('user-message-jump-list');

/// Shows the user-message picker. Returns the chosen entry, or null when the
/// dialog is dismissed.
Future<ChatOutlineEntry?> showUserMessageJumpDialog({
  required BuildContext context,
  required List<ChatOutlineEntry> entries,
  String? initialId,
}) {
  return showTpDialog<ChatOutlineEntry>(
    context: context,
    builder: (_) => _UserMessageJumpDialog(
      entries: entries,
      initialId: initialId,
    ),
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

  /// Resolved row height (two preview lines + row padding + slack), so the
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
    final style = TpTextStyles.of(context).sm;
    final lineHeight = (style.fontSize ?? 12) * (style.height ?? 1.35);
    // Two preview lines + row padding (10 top / 10 bottom) + 4px slack.
    _rowExtent = lineHeight * 2 + 24;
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
    final results = _filtered;
    return TpDialog(
      maxWidth: kUserMessageJumpDialogMaxWidth,
      maxHeight: kUserMessageJumpDialogMaxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.chat.userMessageJumpTitle),
          const SizedBox(height: 12),
          TextField(
            key: kUserMessageJumpFilterKey,
            controller: _filterController,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitFilter(),
            decoration: InputDecoration(
              hintText: l10n.chat.userMessageJumpFilterHint,
              prefixIcon: const Icon(Icons.search),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          if (widget.entries.isEmpty)
            _EmptyLabel(l10n.chat.userMessageJumpEmpty)
          else if (results.isEmpty)
            _EmptyLabel(l10n.chat.userMessageJumpNoMatch)
          else
            Flexible(
              child: ListView.builder(
                key: kUserMessageJumpListKey,
                controller: _scroll,
                itemExtent: _rowExtent,
                itemCount: results.length,
                itemBuilder: (context, i) => _row(context, results[i]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    ({int index, ChatOutlineEntry entry}) row,
  ) {
    final cs = Theme.of(context).colorScheme;
    final style = TpTextStyles.of(context).sm;
    final selected = row.entry.id == _selectedId;
    return Container(
      key: ValueKey('user-message-jump-item-${row.entry.id}'),
      decoration: selected
          ? BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
            )
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _pick(row.entry),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '${row.index + 1}',
                  style: style.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: Text(
                  row.entry.preview,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
          ),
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
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Text(
          label,
          style: TpTextStyles.of(context).sm.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
