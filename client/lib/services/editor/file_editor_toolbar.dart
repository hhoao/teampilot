import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:re_editor/re_editor.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/chat_cubit.dart';
import '../../cubits/editor_cubit.dart';
import '../../cubits/workbench/workbench_cubit.dart';
import '../../cubits/workbench/workbench_tab.dart';
import '../../l10n/l10n_extensions.dart';
import '../selection_ai/selection_ai_menu_specs.dart';
import '../selection_ai/selection_ask_ai.dart';
import '../storage/home_storage.dart';
import 'file_editor_ai_context.dart';

/// Desktop/mobile context menu for [CodeEditor] (right-click / long-press).
class FileEditorContextMenuController implements SelectionToolbarController {
  const FileEditorContextMenuController({
    required this.onMenuOpenChanged,
    this.workspaceId,
    this.filePath,
  });

  final ValueChanged<bool> onMenuOpenChanged;

  /// Owning editor pane, when known. Falls back to the active workbench file
  /// tab for editors mounted outside a workspace pane.
  final String? workspaceId;
  final String? filePath;

  @override
  void hide(BuildContext context) {}

  @override
  void show({
    required BuildContext context,
    required CodeLineEditingController controller,
    required TextSelectionToolbarAnchors anchors,
    Rect? renderRect,
    required LayerLink layerLink,
    required ValueNotifier<bool> visibility,
  }) {
    final l10n = context.l10n;
    final editorCubit = context.read<EditorCubit>();
    // Home-plane storage for the AI-context relative path (app-scoped
    // RepositoryProvider from the shell).
    final storage = context.read<HomeStorage>();
    String? path = filePath;
    String? workspaceId = this.workspaceId;
    if (path == null || workspaceId == null) {
      final workbench = context.read<WorkbenchCubit>();
      for (final entry in workbench.state.byWorkspace.entries) {
        final center = entry.value.center;
        final active = center.groups[center.focusedGroupId]?.activeId;
        if (active?.kind == WorkbenchTabKind.file) {
          path = active!.id;
          workspaceId = entry.key;
          break;
        }
      }
    }
    final readOnly =
        path != null &&
        workspaceId != null &&
        editorCubit.isReadOnly(workspaceId, path);

    final specs = <TpActionMenuSpec>[
      if (!readOnly)
        TpActionMenuSpec.item(
          icon: Icons.content_cut,
          label: l10n.editor.cut,
          onAction: controller.cut,
        ),
      TpActionMenuSpec.item(
        icon: Icons.content_copy,
        label: l10n.editor.copy,
        onAction: controller.copy,
      ),
      ...selectionAiMenuSpecs(
        l10n: l10n,
        copyEnabled: path != null,
        askAiEnabled: path != null && workspaceId != null,
        onCopyAsAiContext: () {
          if (path != null) {
            Clipboard.setData(
              ClipboardData(
                text: formatEditorAiContext(
                  filePath: path,
                  controller: controller,
                  storage: storage,
                ),
              ),
            );
          }
        },
        onAskAi: () {
          if (path == null || workspaceId == null) return;
          final workspace = context
              .read<ChatCubit>()
              .state
              .workspaces
              .firstWhereOrNull(
                (candidate) => candidate.workspaceId == workspaceId,
              );
          if (workspace == null) return;
          unawaited(
            SelectionAskAi.openComposeDialog(
              context,
              aiContext: formatEditorAiContext(
                filePath: path,
                controller: controller,
                storage: storage,
              ),
              workspace: workspace,
              tabScopeId: workspaceId,
            ),
          );
        },
      ),
      if (!readOnly)
        TpActionMenuSpec.item(
          icon: Icons.content_paste,
          label: l10n.editor.paste,
          onAction: controller.paste,
        ),
      const TpActionMenuSpec.divider(),
      TpActionMenuSpec.item(
        icon: Icons.select_all,
        label: l10n.editor.selectAll,
        onAction: controller.selectAll,
      ),
      if (!readOnly && controller.canUndo)
        TpActionMenuSpec.item(
          icon: Icons.undo,
          label: l10n.editor.undoEdit,
          onAction: controller.undo,
        ),
      if (!readOnly && controller.canRedo)
        TpActionMenuSpec.item(
          icon: Icons.redo,
          label: l10n.editor.redoEdit,
          onAction: controller.redo,
        ),
    ];

    unawaited(_showMenu(context, anchors.primaryAnchor, specs));
  }

  Future<void> _showMenu(
    BuildContext context,
    Offset globalPosition,
    List<TpActionMenuSpec> specs,
  ) async {
    onMenuOpenChanged(true);
    try {
      await showTpActionMenuFromSpecs<void>(
        context: context,
        globalPosition: globalPosition,
        specs: specs,
      );
    } finally {
      onMenuOpenChanged(false);
    }
  }
}
