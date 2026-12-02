import 'package:flutter/material.dart';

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
    final body = Theme.of(context).textTheme.bodyMedium;
    return SelectionContainer.disabled(
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
          constraints: const BoxConstraints(maxWidth: 560),
          decoration: BoxDecoration(
            color: scheme.errorContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.error.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                style: body?.copyWith(color: scheme.onSurface),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline, size: 14, color: scheme.error),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      message,
                      style: body?.copyWith(color: scheme.error),
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onRetry,
                  child: Text(retryLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
