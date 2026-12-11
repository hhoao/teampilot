import 'package:material_ui/material_ui.dart';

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
    builder: (context) => AlertDialog(
      key: AppKeys.storageConfirmDialog,
      title: Text(l10n.confirmTitle),
      content: Text(
        includeSessions
            ? l10n.confirmSessionsBody(sessions: sessions, size: size)
            : l10n.confirmDisposableBody(size: size),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          key: AppKeys.storageConfirmDeleteButton,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.confirmDelete),
        ),
      ],
    ),
  );
  return accepted ?? false;
}

/// Asks for a custom retention in days. Returns null when cancelled.
Future<int?> showStorageCutoffDialog(BuildContext context, int currentDays) {
  final controller = TextEditingController(text: '$currentDays');
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.storage.cutoffCustomTitle),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: context.l10n.storage.cutoffCustomLabel,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            final days = int.tryParse(controller.text.trim());
            if (days == null || days < 5 || days > 3650) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(context.l10n.storage.cutoffCustomInvalid),
                ),
              );
              return;
            }
            Navigator.of(context).pop(days);
          },
          child: Text(context.l10n.ok),
        ),
      ],
    ),
  );
}
