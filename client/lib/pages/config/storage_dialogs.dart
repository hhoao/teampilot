import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../utils/ui/app_keys.dart';

/// Confirms a cleanup run. Returns true when the user accepted.
Future<bool> showStorageCleanupConfirm(
  BuildContext context, {
  required int sessions,
  required String size,
  required bool includeSessions,
}) async {
  final l10n = context.l10n.storage;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => TpDialog(
      key: AppKeys.storageConfirmDialog,
      maxWidth: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.confirmTitle),
          SizedBox(height: dialogContext.tpSpacing.lg),
          Text(
            includeSessions
                ? l10n.confirmSessionsBody(sessions: sessions, size: size)
                : l10n.confirmDisposableBody(size: size),
          ),
          TpDialogActions(
            children: [
              TpButton(
                variant: TpButtonVariant.ghost,
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(dialogContext.l10n.cancel),
              ),
              TpButton(
                key: AppKeys.storageConfirmDeleteButton,
                variant: TpButtonVariant.destructive,
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.confirmDelete),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return accepted ?? false;
}

/// Asks for a custom retention in days. Returns null when cancelled.
///
/// Uses [TpTextPromptDialog] and validates the returned text: an out-of-range
/// entry shows a snackbar and re-opens the prompt with the rejected text so the
/// user can correct it without retyping.
Future<int?> showStorageCutoffDialog(
  BuildContext context,
  int currentDays,
) async {
  final l10n = context.l10n.storage;
  final okLabel = context.l10n.ok;
  final cancelLabel = context.l10n.cancel;
  final messenger = ScaffoldMessenger.maybeOf(context);
  var initialText = '$currentDays';
  while (true) {
    final input = await showTpTextPromptDialog(
      context,
      title: l10n.cutoffCustomTitle,
      initialText: initialText,
      labelText: l10n.cutoffCustomLabel,
      confirmLabel: okLabel,
      cancelLabel: cancelLabel,
      maxWidth: 420,
    );
    if (input == null) return null;
    final days = int.tryParse(input.trim());
    if (days != null && days >= 5 && days <= 3650) return days;
    initialText = input;
    messenger?.showSnackBar(SnackBar(content: Text(l10n.cutoffCustomInvalid)));
  }
}
