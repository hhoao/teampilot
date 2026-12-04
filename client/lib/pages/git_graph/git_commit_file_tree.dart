import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';

import '../../models/git_graph.dart';
import '../../services/git/commit_file_tree_rows.dart';
import '../../widgets/file_icon_widget.dart';
import '../../widgets/git/git_changes_tree_list.dart' show GitChangesCountBadge;

/// 提交详情里「树形式」的文件列表：文件夹可逐层折叠，文件行保留状态徽标
/// 与文件名，点击文件由宿主打开内嵌 diff（与扁平列表行为一致）。
class GitCommitFileTree extends StatelessWidget {
  const GitCommitFileTree({
    super.key,
    required this.files,
    required this.collapsedFolderPaths,
    required this.onToggleFolder,
    required this.onOpenFile,
  });

  final List<GitCommitFileChange> files;
  final Set<String> collapsedFolderPaths;
  final ValueChanged<String> onToggleFolder;
  final ValueChanged<GitCommitFileChange> onOpenFile;

  @override
  Widget build(BuildContext context) {
    final rows = visibleCommitFileTreeRows(
      files: files,
      collapsedFolderPaths: collapsedFolderPaths,
    );
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: rows.length,
      itemBuilder: (context, index) => switch (rows[index]) {
        final CommitFolderTreeRow row => _FolderRow(
          key: ValueKey('git-graph-tree-folder-${row.path}'),
          row: row,
          expanded: !collapsedFolderPaths.contains(row.path),
          onTap: () => onToggleFolder(row.path),
        ),
        final CommitFileTreeFileRow row => _FileRow(
          key: ValueKey('git-graph-tree-file-${row.file.path}'),
          file: row.file,
          depth: row.depth,
          onTap: () => onOpenFile(row.file),
        ),
      },
    );
  }
}

/// 行内文字与图标高度（与扁平列表一致）。
const double _rowHeight = 28;
const double _rowVerticalPadding = 3;
const double _rowHorizontalPadding = 10;

/// 每层缩进。
const double _indentWidth = 14;

/// 折叠箭头列宽与它到内容的间距。
const double _chevronWidth = 14;
const double _chevronGap = 4;

/// 行尾状态字母列宽。
const double _badgeWidth = 22;

/// 提交内文件状态对应的徽标颜色。
Color commitFileStatusColor(ColorScheme cs, GitCommitFileStatus status) =>
    switch (status) {
      GitCommitFileStatus.added => const Color(0xFF2EA043),
      GitCommitFileStatus.modified => const Color(0xFFB58900),
      GitCommitFileStatus.deleted => cs.error,
      GitCommitFileStatus.renamed => cs.primary,
      GitCommitFileStatus.typeChanged => Colors.purpleAccent,
    };

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    super.key,
    required this.row,
    required this.expanded,
    required this.onTap,
  });

  final CommitFolderTreeRow row;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TpHover(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      padding: EdgeInsets.fromLTRB(
        _rowHorizontalPadding + row.depth * _indentWidth,
        _rowVerticalPadding,
        _rowHorizontalPadding,
        _rowVerticalPadding,
      ),
      child: SizedBox(
        height: _rowHeight,
        child: Row(
          children: [
            SizedBox(
              width: _chevronWidth,
              height: 16,
              child: Align(
                alignment: Alignment.centerLeft,
                child: AnimatedRotation(
                  turns: expanded ? 0.25 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: _chevronGap),
            Icon(
              expanded ? Icons.folder_open : Icons.folder_outlined,
              size: 16,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                row.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTextStyles.of(context).md,
              ),
            ),
            GitChangesCountBadge(count: row.fileCount),
          ],
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    super.key,
    required this.file,
    required this.depth,
    required this.onTap,
  });

  final GitCommitFileChange file;
  final int depth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = p.basename(file.path);
    return TpHover(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      padding: EdgeInsets.fromLTRB(
        _rowHorizontalPadding +
            depth * _indentWidth +
            _chevronWidth +
            _chevronGap,
        _rowVerticalPadding,
        _rowHorizontalPadding,
        _rowVerticalPadding,
      ),
      child: SizedBox(
        height: _rowHeight,
        child: Row(
          children: [
            FileIconWidget(fileName: name),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTextStyles.of(context).md,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: _badgeWidth,
              child: Text(
                file.status.badge,
                textAlign: TextAlign.center,
                style: TpTextStyles.of(
                  context,
                ).smBoldColored(commitFileStatusColor(cs, file.status)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
