import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../services/chat/send/send_transaction.dart';

/// A user send that failed before its turn landed.
///
/// Rendered from a transcript `BlockEntry` of kind
/// [kTranscriptSendFailureKind]. Keeps the prompt visible and offers a retry
/// that re-runs the original transaction in place.
class SendFailureRow extends StatelessWidget {
  const SendFailureRow({super.key, required this.tx, required this.onRetry});

  final SendTransaction tx;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n.session;
    return _SendFailureCard(
      text: tx.intent.text,
      message: sendFailureText(context, tx.failure?.code),
      retryLabel: l10n.sendFailureRetry,
      onRetry: onRetry,
    );
  }
}

/// Per-failure copy for a failed send, agent-neutral.
String sendFailureText(BuildContext context, SendFailureCode? code) {
  final l10n = context.l10n.session;
  return switch (code) {
    SendFailureCode.journalWrite => l10n.sendFailureJournalWrite,
    SendFailureCode.sessionOpen => l10n.sendFailureSessionOpen,
    SendFailureCode.worktree => l10n.sendFailureWorktree,
    SendFailureCode.connect => l10n.sendFailureConnect,
    SendFailureCode.delivery => l10n.sendFailureDelivery,
    SendFailureCode.interrupted => l10n.sendFailureInterrupted,
    null => l10n.sendFailureFailed,
  };
}

class _SendFailureCard extends StatelessWidget {
  const _SendFailureCard({
    required this.text,
    required this.message,
    required this.retryLabel,
    required this.onRetry,
  });

  final String text;
  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final styles = TpTextStyles.of(context);
    return SelectionContainer.disabled(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // The message keeps the normal user bubble so a failed send still
            // reads as something the user said.
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(text, style: styles.mdColored(scheme.onSurface)),
              ),
            ),
            // The failure reads as the reply side: left-aligned bubble with
            // the reason and the retry action.
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.error_outline, size: 14, color: scheme.error),
                    Text(
                      message,
                      style: styles.xsColored(scheme.onSurfaceVariant),
                    ),
                    OutlinedButton(
                      onPressed: onRetry,
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        foregroundColor: scheme.primary,
                        side: BorderSide(
                          color: scheme.outlineVariant,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(retryLabel, style: styles.xsColored(scheme.primary)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
