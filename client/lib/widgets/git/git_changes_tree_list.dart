import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../cubits/git_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/git_status.dart';
import '../../services/git/git_changes_visible_rows.dart';
import 'package:shared_ui/shared_ui.dart';
import '../tree_indent_guides.dart';
import 'git_change_folder_tile.dart';
import 'git_change_tile.dart';

/// A selected change plus the section it lives in. The same path can appear in
/// more than one section, so the section is part of the identity.
typedef GitChangeSelection = ({
  GitFileChange change,
  GitChangesSection section,
});

/// Flattened git changes tree (Staged + Changes + Unversioned Files sections),
/// mirroring [_FileTreeList] in [FileTreePanel].
class GitChangesTreeList extends StatefulWidget {
  const GitChangesTreeList({
    required this.stagedTreeView,
    required this.changesTreeView,
    required this.unversionedTreeView,
    required this.cubit,
    required this.listScrollController,
    this.horizontalScrollEnabled = true,
    this.selected,
    this.onSelect = _noopSelect,
    required this.onOpenDiff,
    required this.onConfirmDiscard,
    this.onOpenFile,
    this.treeIndentGuidesVisible = true,
    super.key,
  });

  final GitChangesTreeViewData stagedTreeView;
  final GitChangesTreeViewData changesTreeView;
  final GitChangesTreeViewData unversionedTreeView;
  final GitCubit cubit;
  final ScrollController listScrollController;
  final bool horizontalScrollEnabled;

  /// Currently selected change, or null when nothing is selected.
  final GitChangeSelection? selected;

  /// Called with the change and its section when a file row is single-clicked.
  final ValueChanged<GitChangeSelection>? onSelect;
  final ValueChanged<GitChangeSelection> onOpenDiff;
  final ValueChanged<GitFileChange> onConfirmDiscard;
  final ValueChanged<GitFileChange>? onOpenFile;
  final bool treeIndentGuidesVisible;

  @override
  State<GitChangesTreeList> createState() => _GitChangesTreeListState();
}

class _GitChangesTreeListState extends State<GitChangesTreeList> {
  /// Muted while the list scrolls so rows sliding under the pointer do not
  /// flash hover fills. A [ValueNotifier] (not setState) so flipping it never
  /// rebuilds the list — tiles listen individually and only repaint their
  /// hover surface.
  final _hoverEnabled = ValueNotifier<bool>(true);
  final _horizontalScrollController = _SynchronizedHorizontalScrollController();
  var _activeScrolls = 0;

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _activeScrolls++;
      _hoverEnabled.value = false;
      return false;
    }
    if (notification is ScrollEndNotification) {
      _activeScrolls = (_activeScrolls - 1).clamp(0, 1 << 30);
      if (_activeScrolls == 0) {
        _hoverEnabled.value = true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    _horizontalScrollController.dispose();
    _hoverEnabled.dispose();
    super.dispose();
  }

  Future<void> _confirmDiscardFolder(String folderPath) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => TpDialog(
        maxWidth: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TpDialogHeader(
              title: l10n.git.discardFolderConfirmTitle,
              onClose: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(height: 16),
            Text(l10n.git.discardFolderConfirmBody(path: folderPath)),
            TpDialogActions(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(l10n.git.discard),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await widget.cubit.discardFolder(folderPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final minContentWidth = [
          widget.stagedTreeView,
          widget.changesTreeView,
          widget.unversionedTreeView,
        ].fold<double>(0, (width, view) {
          if (view.rows.isEmpty) return width;
          return math.max(
            width,
            gitChangesMinContentWidth(
              rows: view.rows,
              fileLabelStyle: TpTextStyles.of(context).md,
              folderLabelStyle: TpTextStyles.of(context).md,
              textScaler: MediaQuery.textScalerOf(context),
            ),
          );
        });
        final scrollExtent = widget.horizontalScrollEnabled
            ? math.max(0.0, minContentWidth - constraints.maxWidth)
            : 0.0;
        final stagedGuideLayout = _guideLayout(widget.stagedTreeView);
        final changesGuideLayout = _guideLayout(widget.changesTreeView);
        final unversionedGuideLayout = _guideLayout(widget.unversionedTreeView);

        final list = Scrollbar(
          controller: widget.listScrollController,
          thumbVisibility: true,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: CustomScrollView(
              scrollCacheExtent: ScrollCacheExtent.pixels(400),
              controller: widget.listScrollController,
              slivers: [
                if (widget.stagedTreeView.totalCount > 0)
                  ..._sectionSlivers(
                    view: widget.stagedTreeView,
                    section: GitChangesSection.staged,
                    scrollExtent: scrollExtent,
                    guideLayout: stagedGuideLayout,
                  ),
                if (widget.changesTreeView.totalCount > 0)
                  ..._sectionSlivers(
                    view: widget.changesTreeView,
                    section: GitChangesSection.changes,
                    scrollExtent: scrollExtent,
                    guideLayout: changesGuideLayout,
                  ),
                if (widget.unversionedTreeView.totalCount > 0)
                  ..._sectionSlivers(
                    view: widget.unversionedTreeView,
                    section: GitChangesSection.unversioned,
                    scrollExtent: scrollExtent,
                    guideLayout: unversionedGuideLayout,
                  ),
              ],
            ),
          ),
        );
        if (!widget.horizontalScrollEnabled || scrollExtent == 0) return list;
        return Scrollbar(
          controller: _horizontalScrollController,
          thumbVisibility: true,
          child: list,
        );
      },
    );
  }

  TreeIndentGuideLayout _guideLayout(GitChangesTreeViewData view) =>
      TreeIndentGuideLayout.fromRows(
        rows: [
          for (final row in view.rows)
            (path: row.folderPath ?? row.change!.path, depth: row.depth),
        ],
      );

  /// Header + rows slivers for one section. Callers skip the whole group
  /// (header included) when [GitChangesTreeViewData.totalCount] is 0, so an
  /// empty section renders nothing at all.
  List<Widget> _sectionSlivers({
    required GitChangesTreeViewData view,
    required GitChangesSection section,
    required double scrollExtent,
    required TreeIndentGuideLayout guideLayout,
  }) {
    return [
      SliverToBoxAdapter(
        child: _GitChangesRootHeader(
          section: section,
          title: switch (section) {
            GitChangesSection.staged => context.l10n.git.stagedChanges,
            GitChangesSection.changes => context.l10n.git.changes,
            GitChangesSection.unversioned => context.l10n.git.unversionedFiles,
          },
          totalCount: view.totalCount,
          allSelected: view.allSelected,
          noneSelected: view.noneSelected,
          onToggleAll: () {
            if (section == GitChangesSection.staged) {
              unawaited(widget.cubit.unstageSection(section));
            } else {
              unawaited(widget.cubit.stageSection(section));
            }
          },
        ),
      ),
      if (view.rows.isNotEmpty)
        SliverFixedExtentList(
          itemExtent: kGitChangesRowExtent,
          delegate: SliverChildBuilderDelegate(
            (context, index) => _buildTreeRow(
              view.rows[index],
              section,
              scrollExtent,
              guideLayout,
            ),
            childCount: view.rows.length,
          ),
        ),
    ];
  }

  Widget _buildTreeRow(
    GitChangesVisibleRow row,
    GitChangesSection section,
    double scrollExtent,
    TreeIndentGuideLayout guideLayout,
  ) {
    final tile = _buildTile(row, section, scrollExtent);
    if (!widget.treeIndentGuidesVisible) return tile;
    final canScroll = widget.horizontalScrollEnabled && scrollExtent > 0;
    return TreeIndentGuides(
      layout: guideLayout,
      path: row.folderPath ?? row.change!.path,
      depth: row.depth,
      indentWidth: kGitChangesIndentWidth,
      lineOffset:
          kGitChangesRowHorizontalPadding +
          kGitChangesNodePaddingLeft +
          kGitChangesChevronWidth / 2,
      repaint: canScroll ? _horizontalScrollController : null,
      offsetBuilder: canScroll ? _horizontalOffset : null,
      child: tile,
    );
  }

  double _horizontalOffset() => _horizontalScrollController.hasClients
      ? _horizontalScrollController.offset
      : 0;

  Widget _buildTile(
    GitChangesVisibleRow row,
    GitChangesSection section,
    double scrollExtent,
  ) {
    final keyPrefix = switch (section) {
      GitChangesSection.staged => 'staged',
      GitChangesSection.changes => 'changes',
      GitChangesSection.unversioned => 'unversioned',
    };
    final horizontalController =
        widget.horizontalScrollEnabled && scrollExtent > 0
        ? _horizontalScrollController
        : null;
    if (row.isFolder) {
      return GitChangeFolderTile(
        key: ValueKey('$keyPrefix:folder:${row.folderPath}'),
        folderPath: row.folderPath!,
        name: row.name!,
        depth: row.depth,
        subtreeSelectedCount: row.subtreeSelectedCount,
        subtreeTotalCount: row.subtreeTotalCount,
        cubit: widget.cubit,
        hoverEnabled: _hoverEnabled,
        horizontalScrollController: horizontalController,
        scrollExtent: scrollExtent,
        onStage: () => unawaited(
          widget.cubit.stageFolder(row.folderPath!, section),
        ),
        onUnstage: () => unawaited(
          widget.cubit.unstageFolder(row.folderPath!, section),
        ),
        onDiscardFolder: section == GitChangesSection.staged
            ? null
            : () => unawaited(_confirmDiscardFolder(row.folderPath!)),
      );
    }

    final change = row.change!;
    final canOpenFile =
        widget.onOpenFile != null && change.kind != GitChangeKind.deleted;
    return GitChangeTile(
      key: ValueKey('$keyPrefix:file:${change.path}'),
      change: change,
      depth: row.depth,
      selected:
          widget.selected?.section == section &&
          widget.selected?.change.path == change.path,
      hoverEnabled: _hoverEnabled,
      horizontalScrollController: horizontalController,
      scrollExtent: scrollExtent,
      onSelect: () => widget.onSelect?.call((change: change, section: section)),
      onOpenDiff: () => widget.onOpenDiff((change: change, section: section)),
      onOpenFile: canOpenFile ? () => widget.onOpenFile!(change) : null,
      onStage: () => unawaited(widget.cubit.stageFile(change)),
      onUnstage: () => unawaited(widget.cubit.unstageFile(change)),
      onDiscard: section == GitChangesSection.staged
          ? null
          : () => widget.onConfirmDiscard(change),
    );
  }
}

class _SynchronizedScrollPosition extends ScrollPositionWithSingleContext {
  _SynchronizedScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  void syncTo(double value) => forcePixels(value);
}

class _SynchronizedHorizontalScrollController extends ScrollController {
  final _positionListeners = <ScrollPosition, VoidCallback>{};
  var _syncing = false;

  // Scrollbar needs one position; listeners keep all row scrollables aligned.
  @override
  List<ScrollPosition> get positions =>
      _positionListeners.isEmpty ? const [] : [_positionListeners.keys.first];

  @override
  ScrollPosition get position {
    assert(_positionListeners.isNotEmpty, 'ScrollController not attached.');
    return _positionListeners.keys.first;
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _SynchronizedScrollPosition(
      physics: physics,
      context: context,
      initialPixels: hasClients ? positions.first.pixels : initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    position.removeListener(notifyListeners);
    void listener() => _onPositionChanged(position);
    _positionListeners[position] = listener;
    position.addListener(listener);
  }

  @override
  void detach(ScrollPosition position) {
    final listener = _positionListeners.remove(position);
    if (listener != null) position.removeListener(listener);
    super.detach(position);
  }

  void _onPositionChanged(ScrollPosition source) {
    if (_syncing) return;
    _syncFrom(source);
    notifyListeners();
  }

  void _syncFrom(ScrollPosition source) {
    final offset = source.pixels;
    _syncing = true;
    try {
      for (final position in _positionListeners.keys) {
        if (position == source || !position.hasContentDimensions) continue;
        if (position is _SynchronizedScrollPosition) {
          position.syncTo(
            offset.clamp(position.minScrollExtent, position.maxScrollExtent),
          );
        }
      }
    } finally {
      _syncing = false;
    }
  }
}

/// Default [GitChangesTreeList.onSelect] when a caller does not wire selection
/// yet (the panel owns the selected change; unmodified call sites stay valid).
void _noopSelect(GitChangeSelection _) {}

/// Top-level section header: a tri-state select-all checkbox plus the change
/// count badge, rendered as the first sliver of each section group.
class _GitChangesRootHeader extends StatelessWidget {
  const _GitChangesRootHeader({
    required this.section,
    required this.title,
    required this.totalCount,
    required this.allSelected,
    required this.noneSelected,
    required this.onToggleAll,
  });

  final GitChangesSection section;
  final String title;
  final int totalCount;
  final bool allSelected;
  final bool noneSelected;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final triState = totalCount == 0
        ? false
        : allSelected
        ? true
        : noneSelected
        ? false
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 0, 2),
      child: Row(
        children: [
          SizedBox(
            width: kGitChangesCheckboxWidth,
            height: kGitChangesCheckboxWidth,
            child: Checkbox(
              key: ValueKey('git-section-toggle-${section.name}'),
              value: triState,
              tristate: true,
              onChanged: (_) => onToggleAll(),
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              title,
              style: TpTextStyles.of(
                context,
              ).xsBoldWideColored(cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 2),
          GitChangesCountBadge(count: totalCount),
        ],
      ),
    );
  }
}

class GitChangesCountBadge extends StatelessWidget {
  const GitChangesCountBadge({required this.count, super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$count',
        style: TpTextStyles.of(context).xsColored(cs.onSurfaceVariant),
      ),
    );
  }
}
