import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import 'diff_git_actions.dart';

/// Right-click menu for the diff page: file operations plus the git actions
/// valid for this diff mode.
abstract final class DiffContextMenu {
  static Future<void> show({
    required BuildContext context,
    required TapDownDetails tapDetails,
    required String absolutePath,
    required String relativePath,
    required DiffGitActions actions,
    required VoidCallback onCopy,
    required VoidCallback onSelectAll,
    required VoidCallback onOpenFile,
    required VoidCallback onRename,
    required VoidCallback onDelete,
    required VoidCallback onOpenInFileManager,
    required VoidCallback onOpenInTerminal,
  }) async {
    final l10n = context.l10n;
    final specs = <TpActionMenuSpec>[
      TpActionMenuSpec.item(
        value: 'copy',
        icon: Icons.content_copy,
        label: l10n.editor.copy,
      ),
      TpActionMenuSpec.item(
        value: 'select_all',
        icon: Icons.select_all,
        label: l10n.editor.selectAll,
      ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: 'open',
        icon: Icons.file_open_outlined,
        label: l10n.git.openFile,
      ),
      TpActionMenuSpec.item(
        value: 'copy_path',
        icon: Icons.copy,
        label: l10n.git.copyPath,
      ),
      TpActionMenuSpec.item(
        value: 'copy_relative',
        icon: Icons.copy_all_outlined,
        label: l10n.fileTree.copyRelativePath,
      ),
      const TpActionMenuSpec.divider(),
      if (actions.onStageFile != null)
        TpActionMenuSpec.item(
          value: 'stage_file',
          icon: Icons.add,
          label: l10n.git.stageFile,
          enabled: !actions.busy,
        ),
      if (actions.onUnstageFile != null)
        TpActionMenuSpec.item(
          value: 'unstage_file',
          icon: Icons.remove,
          label: l10n.git.unstageFile,
          enabled: !actions.busy,
        ),
      if (actions.onDiscardFile != null)
        TpActionMenuSpec.item(
          value: 'discard_file',
          icon: Icons.undo,
          label: l10n.git.discard,
          destructive: true,
          enabled: !actions.busy,
        ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: 'rename',
        icon: Icons.drive_file_rename_outline,
        label: l10n.fileTree.rename,
      ),
      TpActionMenuSpec.item(
        value: 'delete',
        icon: Icons.delete_outline,
        label: l10n.delete.delete,
        destructive: true,
      ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        value: 'file_manager',
        icon: Icons.folder_open_outlined,
        label: l10n.fileTree.openInFileManager,
      ),
      TpActionMenuSpec.item(
        value: 'terminal',
        icon: Icons.terminal,
        label: l10n.fileTree.openInTerminal,
      ),
    ];
    final value = await showTpActionMenuFromSpecsAtTap<String>(
      context: context,
      tapDetails: tapDetails,
      specs: specs,
    );
    if (!context.mounted || value == null) return;
    switch (value) {
      case 'copy':
        onCopy();
      case 'select_all':
        onSelectAll();
      case 'open':
        onOpenFile();
      case 'copy_path':
        await Clipboard.setData(ClipboardData(text: absolutePath));
      case 'copy_relative':
        await Clipboard.setData(ClipboardData(text: relativePath));
      case 'stage_file':
        await actions.onStageFile!();
      case 'unstage_file':
        await actions.onUnstageFile!();
      case 'discard_file':
        await actions.onDiscardFile!();
      case 'rename':
        onRename();
      case 'delete':
        onDelete();
      case 'file_manager':
        onOpenInFileManager();
      case 'terminal':
        onOpenInTerminal();
    }
  }
}
