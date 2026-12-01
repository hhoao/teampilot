import 'package:material_ui/material_ui.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/app_localizations.dart';

enum FileTreeHeaderAction {
  refresh,
  reveal,
  collapseAll,
  toggleFilter,
  toggleHidden,
  copy,
}

/// Compact header overflow menu when the file-tree panel is too narrow for
/// inline action buttons.
class FileTreeHeaderOverflowMenu extends StatelessWidget {
  const FileTreeHeaderOverflowMenu({
    required this.l10n,
    required this.showHiddenFiles,
    required this.filterVisible,
    required this.hasExpandedFolders,
    required this.canCopy,
    required this.onRefresh,
    required this.onReveal,
    required this.onCollapseAll,
    required this.onToggleFilter,
    required this.onToggleHidden,
    required this.onCopy,
    super.key,
  });

  final AppLocalizations l10n;
  final bool showHiddenFiles;
  final bool filterVisible;
  final bool hasExpandedFolders;
  final bool canCopy;
  final VoidCallback onRefresh;
  final VoidCallback onReveal;
  final VoidCallback onCollapseAll;
  final VoidCallback onToggleFilter;
  final VoidCallback onToggleHidden;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return TpActionMenuButton(
      tooltip: l10n.fileTree.fileTree,
      icon: Icon(Icons.more_vert, size: context.tpIconSizes.sm),
      size: TpIconButton.kCompactSize,
      specs: [
        TpActionMenuSpec.item(
          value: FileTreeHeaderAction.refresh,
          icon: Icons.refresh,
          label: l10n.fileTree.refresh,
        ),
        TpActionMenuSpec.item(
          value: FileTreeHeaderAction.reveal,
          icon: Icons.my_location_outlined,
          label: l10n.fileTree.revealActiveFile,
        ),
        if (hasExpandedFolders)
          TpActionMenuSpec.item(
            value: FileTreeHeaderAction.collapseAll,
            icon: Icons.unfold_less,
            label: l10n.treeCollapseAllFolders,
          ),
        TpActionMenuSpec.item(
          value: FileTreeHeaderAction.toggleFilter,
          icon: filterVisible ? Icons.search_off : Icons.search,
          label: filterVisible
              ? l10n.fileTree.hideFilter
              : l10n.fileTree.showFilter,
        ),
        TpActionMenuSpec.item(
          value: FileTreeHeaderAction.toggleHidden,
          icon: showHiddenFiles
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          label: showHiddenFiles ? 'Hide hidden files' : 'Show hidden files',
        ),
        TpActionMenuSpec.item(
          value: FileTreeHeaderAction.copy,
          icon: Icons.copy,
          label: l10n.copy,
          enabled: canCopy,
        ),
      ],
      onSelected: (action) {
        switch (action as FileTreeHeaderAction) {
          case FileTreeHeaderAction.refresh:
            onRefresh();
          case FileTreeHeaderAction.reveal:
            onReveal();
          case FileTreeHeaderAction.collapseAll:
            onCollapseAll();
          case FileTreeHeaderAction.toggleFilter:
            onToggleFilter();
          case FileTreeHeaderAction.toggleHidden:
            onToggleHidden();
          case FileTreeHeaderAction.copy:
            onCopy();
        }
      },
    );
  }
}
