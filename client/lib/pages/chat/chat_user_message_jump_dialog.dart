import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'chat_outline.dart';

const double kUserMessageJumpDialogMaxWidth = 680;
const double kUserMessageJumpDialogMaxHeight = 640;

const Key kUserMessageJumpFilterKey = Key('user-message-jump-filter');
const Key kUserMessageJumpListKey = Key('user-message-jump-list');

const double _kRowIconBox = 28;
const double _kRowVerticalPadding = 10;

/// Shows the user-message picker, styled like the workspace search dialog: a
/// rounded search pill over a section header and hover rows. Returns the chosen
/// entry, or null when the dialog is dismissed.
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

  /// Resolved row height (icon box or one text line, whichever is taller, plus
  /// row padding and slack), so the ListView extent and the initial offset
  /// match whatever text scale the theme applies.
  late double _rowExtent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final style = TpTextStyles.of(context).md;
    final lineHeight = (style.fontSize ?? 14) * (style.height ?? 1.35);
    final content = lineHeight < _kRowIconBox ? _kRowIconBox : lineHeight;
    _rowExtent = content + _kRowVerticalPadding * 2 + 2;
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

  void _clearFilter() {
    _filterController.clear();
    setState(() {});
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
    final styles = TpTextStyles.of(context);
    final results = _filtered;
    return TpDialog(
      maxWidth: kUserMessageJumpDialogMaxWidth,
      maxHeight: kUserMessageJumpDialogMaxHeight,
      contentPadding: EdgeInsets.zero,
      backgroundColor: cs.surface,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 44,
                child: TextField(
                  key: kUserMessageJumpFilterKey,
                  controller: _filterController,
                  autofocus: true,
                  style: styles.mdColored(cs.onSurface),
                  decoration: tpSearchPillDecoration(
                    context,
                    hintText: l10n.chat.userMessageJumpFilterHint,
                    suffixIcon: _filterController.text.isEmpty
                        ? null
                        : TpIconButton(
                            icon: Icons.clear,
                            compact: true,
                            size: TpIconButton.kCompactSize,
                            onTap: _clearFilter,
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submitFilter(),
                ),
              ),
              const SizedBox(height: 12),
              if (widget.entries.isEmpty)
                _EmptyResults(label: l10n.chat.userMessageJumpEmpty)
              else if (results.isEmpty)
                _EmptyResults(label: l10n.chat.userMessageJumpNoMatch)
              else ...[
                _SectionHeader(label: l10n.chat.userMessageJumpTitle),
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ({int index, ChatOutlineEntry entry}) row) {
    final cs = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    final selected = row.entry.id == _selectedId;
    return TpHover(
      key: ValueKey('user-message-jump-item-${row.entry.id}'),
      onTap: () => _pick(row.entry),
      borderRadius: BorderRadius.circular(10),
      hoverColor: cs.onSurface.withValues(alpha: 0.05),
      backgroundColor: selected ? cs.primary.withValues(alpha: 0.10) : null,
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: _kRowVerticalPadding,
      ),
      child: Row(
        children: [
          SizedBox(
            width: _kRowIconBox,
            height: _kRowIconBox,
            child: Icon(
              Icons.chat_bubble_outline_rounded,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              row.entry.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: styles.mdColored(cs.onSurface),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '#${row.index + 1}',
            style: styles.xsColored(cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
      child: Text(
        label,
        style: TpTextStyles.of(context).mdSemiboldColored(cs.onSurfaceVariant),
      ),
    );
  }
}

class _EmptyResults extends StatelessWidget {
  const _EmptyResults({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: context.tpIconSizes.lg,
              color: cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TpTextStyles.of(context).mdColored(cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
