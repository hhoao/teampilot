import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/file_tree_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../utils/debounce/debounce.dart';
import '../app_toast/app_toast.dart';

Future<void> promptRenamePath(
  BuildContext context, {
  required FileTreeCubit cubit,
  required String path,
  required String currentName,
}) async {
  final l10n = context.l10n;
  final name = await showTpTextPromptDialog(
    context,
    title: l10n.fileTree.renameTitle,
    initialText: currentName,
    hintText: l10n.fileTree.createNameHint,
    confirmLabel: l10n.fileTree.rename,
  );
  if (!context.mounted || name == null || name.trim().isEmpty) return;
  await runFileTreeOp(
    context,
    () => cubit.renameItem(path, name),
    success: l10n.fileTree.renameDone,
  );
}

Future<void> confirmDeletePath(
  BuildContext context, {
  required FileTreeCubit cubit,
  required String targetPath,
  required String targetName,
}) async {
  final l10n = context.l10n;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => TpDialog(
      maxWidth: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.fileTree.deleteItemTitle),
          const SizedBox(height: 16),
          Text(l10n.fileTree.deleteItemConfirm(name: targetName)),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: throttledOnPressed('file_tree_delete', () {
                  Navigator.pop(ctx, true);
                }),
                child: Text(l10n.delete.delete),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await runFileTreeOp(
    context,
    () => cubit.deletePath(targetPath),
    success: l10n.fileTree.deleteDone,
  );
}

Future<void> runFileTreeOp(
  BuildContext context,
  Future<void> Function() action, {
  required String success,
  VoidCallback? onSuccess,
}) async {
  try {
    await action();
    if (!context.mounted) return;
    onSuccess?.call();
    AppToast.show(context, message: success, variant: TpToastVariant.success);
  } on FileTreeOperationException catch (e) {
    if (!context.mounted) return;
    AppToast.show(
      context,
      message: mapFileTreeError(context, e.message),
      variant: TpToastVariant.error,
    );
  } on Object catch (e) {
    if (!context.mounted) return;
    AppToast.show(
      context,
      message: e.toString(),
      variant: TpToastVariant.error,
    );
  }
}

String mapFileTreeError(BuildContext context, String key) {
  final l10n = context.l10n;
  return switch (key) {
    'invalid name' => l10n.fileTree.invalidName,
    'target already exists' => l10n.fileTree.itemExists,
    'source missing' => l10n.fileTree.sourceMissing,
    'invalid paste target' => l10n.fileTree.invalidPasteTarget,
    _ => key,
  };
}
