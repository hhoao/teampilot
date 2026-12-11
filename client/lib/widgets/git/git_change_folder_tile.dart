import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubits/git_cubit.dart';
import '../../services/git/git_changes_visible_rows.dart';
import 'package:shared_ui/shared_ui.dart';
import '../light_hover_row.dart';
import 'git_context_menu.dart';

/// Folder row in the git changes tree view. IDEA-style: a tri-state stage
/// checkbox, chevron toggle on click, context menu on right-click.
class GitChangeFolderTile extends StatelessWidget {
  const GitChangeFolderTile({
    required this.folderPath,
    required this.name,
    required this.depth,
    required this.subtreeSelectedCount,
    required this.subtreeTotalCount,
    required this.cubit,
    required this.onStage,
    required this.onUnstage,
    required this.onDiscardFolder,
    this.hoverEnabled,
    this.horizontalScrollController,
    this.scrollExtent,
    super.key,
  });

  final String folderPath;
  final String name;
  final int depth;
  final int subtreeSelectedCount;
  final int subtreeTotalCount;
  final GitCubit cubit;
  final VoidCallback onStage;
  final VoidCallback onUnstage;

  /// Discards the folder's working-tree changes. Null for staged folders, whose
  /// only reversible action is unstage; the menu then hides the discard item.
  final VoidCallback? onDiscardFolder;

  /// Whether the hover highlight is live. A listenable because it flips while
  /// the list scrolls — listeners rebuild only the hover surface, not the row.
  /// Null (default) keeps hover always on.
  final ValueListenable<bool>? hoverEnabled;

  final ScrollController? horizontalScrollController;
  final double? scrollExtent;

  /// Shared always-on listenable for tiles constructed without [hoverEnabled].
  static final ValueListenable<bool> _hoverAlwaysOn = ValueNotifier<bool>(true);

  bool? get _triState => subtreeTotalCount == 0
      ? false
      : subtreeSelectedCount == subtreeTotalCount
      ? true
      : subtreeSelectedCount == 0
      ? false
      : null;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isExpanded = context.select<GitCubit, bool>(
      (c) => c.state.expandedFolderPaths.contains(folderPath),
    );

    final leading = <Widget>[
      SizedBox(width: depth * kGitChangesIndentWidth),
      SizedBox(
        width: kGitChangesChevronWidth,
        height: 16,
        // Flush the 16px glyph to the left edge of the 18px column so
        // it aligns with the parent folder's checkbox left edge.
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedRotation(
            turns: isExpanded ? 0.25 : 0.0,
            duration: const Duration(milliseconds: 150),
            child: Icon(
              Icons.chevron_right,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
      SizedBox(
        width: kGitChangesCheckboxColumnWidth,
        height: kGitChangesCheckboxWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: kGitChangesCheckboxHPadding,
          ),
          child: Checkbox(
            value: _triState,
            tristate: true,
            onChanged: (_) => _triState == true ? onUnstage() : onStage(),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ),
      const SizedBox(width: 4),
      Icon(
        isExpanded ? Icons.folder_open : Icons.folder_outlined,
        color: cs.onSurfaceVariant,
      ),
      const SizedBox(width: 6),
    ];
    final controller = horizontalScrollController;
    final labelStyle = TpTextStyles.of(context).md;
    final rowContent = SizedBox(
      width: double.infinity,
      height: kGitChangesNodeHeight,
      child: controller == null
          ? Row(
              children: [
                ...leading,
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                controller: controller,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: constraints.maxWidth + (scrollExtent ?? 0),
                  child: Row(
                    children: [
                      ...leading,
                      Text(
                        name,
                        maxLines: 1,
                        softWrap: false,
                        style: labelStyle,
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );

    return RepaintBoundary(
      child: ValueListenableBuilder<bool>(
        valueListenable: hoverEnabled ?? _hoverAlwaysOn,
        child: rowContent,
        builder: (context, hoverOn, child) => LightHoverRow(
          onTap: () => cubit.toggleFolderExpanded(folderPath),
          onSecondaryTapDown: (details) => unawaited(
            GitFolderContextMenu.show(
              context: context,
              tapDetails: details,
              folderPath: folderPath,
              onStage: onStage,
              onUnstage: onUnstage,
              onDiscardFolder: onDiscardFolder,
            ),
          ),
          hoverColor: hoverOn ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          padding: EdgeInsets.fromLTRB(
            kGitChangesNodePaddingLeft + kGitChangesRowHorizontalPadding,
            kGitChangesRowVerticalPadding,
            kGitChangesNodePaddingRight + kGitChangesRowHorizontalPadding,
            kGitChangesRowVerticalPadding,
          ),
          child: child!,
        ),
      ),
    );
  }
}
