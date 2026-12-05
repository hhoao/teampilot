import 'package:material_ui/material_ui.dart';

import '../../services/chat/send/send_transaction.dart';

/// Finder key for the History mailbox Queued strip.
const Key kSessionHistoryMailboxQueuedStripKey = ValueKey(
  'session-history-mailbox-queued-strip',
);

/// Compose-adjacent list of accepted mailbox `SendTransaction`s.
///
/// The pod's send state is the single source: rows disappear when the
/// transaction lands or is dismissed, so this widget keeps no queue of its own.
class HistoryMailboxQueuedStrip extends StatelessWidget {
  const HistoryMailboxQueuedStrip({
    required this.mails,
    required this.onDismiss,
    super.key,
  });

  final List<SendTransaction> mails;
  final void Function(String id) onDismiss;

  @override
  Widget build(BuildContext context) {
    if (mails.isEmpty) return const SizedBox.shrink();
    return Column(
      key: kSessionHistoryMailboxQueuedStripKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tx in mails)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Material(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.outgoing_mail, size: 18),
                title: Text(tx.intent.text, maxLines: 2),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => onDismiss(tx.id),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
