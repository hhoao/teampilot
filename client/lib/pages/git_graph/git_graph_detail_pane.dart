import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/git_graph_cubit.dart';
import '../../cubits/layout_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/git_compare.dart';
import '../../models/diff_identity.dart';
import '../../models/git_graph.dart';
import '../../models/layout_preferences.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import '../../widgets/diff/diff_viewer.dart';
import 'git_commit_file_tree.dart';

/// 右侧详情栏：选中提交的元数据 + 文件列表；点击文件切换内嵌 diff 视图，
/// diff 文本由 cubit.openCommitFile 加载，渲染复用 widgets/diff/diff_viewer.dart。
///
/// [LayoutPreferences.gitCommitFileOpenMode] 默认 `tab`：在工作区标签页打开该文件
/// 的 diff，详情栏保留文件列表；设为 `inline` 时改用内嵌 diff 视图。
class GitGraphDetailPane extends StatelessWidget {
  const GitGraphDetailPane({
    super.key,
    required this.workspaceId,
    required this.onBack,
  });

  final String workspaceId;

  /// 收起详情栏（清除当前选中提交）；宿主决定具体行为（如 `selectCommit(null)`）。
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<GitGraphCubit, GitGraphState>(
      builder: (context, state) {
        if (state.detailLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        final detail = state.commitDetail;
        if (detail == null) {
          return _EmptyHint(message: context.l10n.gitGraph.selectCommit);
        }
        final openPath = state.openFilePath;
        if (openPath != null) {
          GitCommitFileChange? match;
          for (final file in detail.files) {
            if (file.path == openPath) {
              match = file;
              break;
            }
          }
          final openFile = match;
          return _FileDiffView(
            filePath: openPath,
            diffLoading: state.fileDiffLoading,
            diffText: state.fileDiffText ?? '',
            // 忽略空白 / 显示全部需要按同一提交重新取 diff。
            reloadDiff: openFile == null
                ? null
                : (ignoreWhitespace, fullContext) =>
                      context.read<GitGraphCubit>().commitFileDiffText(
                        openFile,
                        ignoreWhitespace: ignoreWhitespace,
                        fullContext: fullContext,
                      ),
          );
        }
        return _CommitSummary(
          detail: detail,
          workspaceId: workspaceId,
          onBack: onBack,
        );
      },
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TpTextStyles.of(
          context,
        ).smColored(Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _CommitSummary extends StatefulWidget {
  const _CommitSummary({
    required this.detail,
    required this.workspaceId,
    required this.onBack,
  });

  final GitCommitDetail detail;
  final String workspaceId;
  final VoidCallback onBack;

  @override
  State<_CommitSummary> createState() => _CommitSummaryState();
}

class _CommitSummaryState extends State<_CommitSummary> {
  /// 文件列表是否以树形式展示；切换提交时保留用户的视图选择。
  bool _treeView = false;

  /// 已折叠的文件夹路径（默认全部展开，切换提交后残留路径自然失配）。
  final Set<String> _collapsedFolders = {};

  void _toggleTreeView() => setState(() => _treeView = !_treeView);

  void _toggleFolder(String path) => setState(() {
    if (!_collapsedFolders.remove(path)) _collapsedFolders.add(path);
  });

  /// 按偏好打开提交内文件：内嵌 diff，或在工作区标签页打开。
  Future<void> _openFile(GitCommitFileChange file) async {
    final cubit = context.read<GitGraphCubit>();
    final mode = context
        .read<LayoutCubit>()
        .state
        .preferences
        .gitCommitFileOpenMode;
    final parents = widget.detail.parents;
    // 根提交没有父提交可比较，标签页的 compare 身份无从表达，退回内嵌。
    if (mode == GitCommitFileOpenMode.inline || parents.isEmpty) {
      await cubit.openCommitFile(file);
      return;
    }

    final diffText = await cubit.commitFileDiffText(file);
    if (!mounted) return;
    final repoRoot = cubit.state.repoRoot;
    context.read<WorkbenchEditorOpener>().openDiff(
      workspaceId: widget.workspaceId,
      identity: CompareDiffIdentity(
        absolutePath: p.join(repoRoot, file.path),
        repoRoot: repoRoot,
        left: GitCompareRef(parents.first),
        right: GitCompareRef(widget.detail.hash),
      ),
      title: p.basename(file.path),
      diffText: diffText ?? '',
      reloadDiff: (ignoreWhitespace, fullContext) => cubit.commitFileDiffText(
        file,
        ignoreWhitespace: ignoreWhitespace,
        fullContext: fullContext,
      ),
      asNewTab: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.detail;
    final cs = Theme.of(context).colorScheme;

    final Widget filesView;
    if (detail.files.isEmpty) {
      filesView = _EmptyHint(message: context.l10n.diff.noChanges);
    } else if (_treeView) {
      filesView = GitCommitFileTree(
        files: detail.files,
        collapsedFolderPaths: _collapsedFolders,
        onToggleFolder: _toggleFolder,
        onOpenFile: (file) => unawaited(_openFile(file)),
      );
    } else {
      filesView = _FileList(
        files: detail.files,
        onOpen: (file) => unawaited(_openFile(file)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    detail.subject,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TpTextStyles.of(context).mdBold,
                  ),
                ),
              ),
              TpIconButton(
                icon: Icons.close_rounded,
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onTap: widget.onBack,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
          child: Text(
            '${detail.authorName} · '
            '${DateFormat.yMMMd(context.l10n.localeName).format(detail.authorDate.toLocal())}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TpTextStyles.of(context).xsColored(cs.onSurfaceVariant),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  detail.hash,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TpTextStyles.of(
                    context,
                  ).xsColored(cs.onSurfaceVariant),
                ),
              ),
              TpIconButton(
                key: const ValueKey('git-graph-commit-files-view-toggle'),
                icon: _treeView
                    ? Icons.view_list_outlined
                    : Icons.account_tree_outlined,
                compact: true,
                tooltip: _treeView
                    ? context.l10n.gitGraph.showAsList
                    : context.l10n.gitGraph.showAsTree,
                onTap: _toggleTreeView,
              ),
              TpIconButton(
                icon: Icons.copy_rounded,
                compact: true,
                tooltip: context.l10n.gitGraph.hashCopied,
                onTap: () => unawaited(_copyHash(context)),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
        Expanded(child: filesView),
      ],
    );
  }

  Future<void> _copyHash(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: widget.detail.hash));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(context.l10n.gitGraph.hashCopied)));
  }
}

class _FileList extends StatelessWidget {
  const _FileList({required this.files, required this.onOpen});

  final List<GitCommitFileChange> files;
  final ValueChanged<GitCommitFileChange> onOpen;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: files.length,
      itemBuilder: (context, index) {
        final file = files[index];
        return _FileRow(
          key: ValueKey('git-graph-file-${file.path}'),
          file: file,
          onTap: () => onOpen(file),
        );
      },
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({super.key, required this.file, required this.onTap});

  final GitCommitFileChange file;
  final VoidCallback onTap;

  String get _label => file.previousPath == null
      ? file.path
      : '${file.previousPath} → ${file.path}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = commitFileStatusColor(cs, file.status);
    return TpHover(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: SizedBox(
        height: 28,
        child: Row(
          children: [
            Container(
              width: 16,
              height: 16,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                file.status.badge,
                style: TpTextStyles.of(context).xsBoldColored(color),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTextStyles.of(context).md,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileDiffView extends StatelessWidget {
  const _FileDiffView({
    required this.filePath,
    required this.diffLoading,
    required this.diffText,
    this.reloadDiff,
  });

  final String filePath;
  final bool diffLoading;
  final String diffText;

  /// 提供后 diff 工具栏才显示「忽略空白」「显示全部」。
  final Future<String?> Function(bool ignoreWhitespace, bool fullContext)?
  reloadDiff;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
          child: Row(
            children: [
              TpIconButton(
                icon: Icons.arrow_back_rounded,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onTap: () => context.read<GitGraphCubit>().closeFileDiff(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  filePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TpTextStyles.of(context).smSemibold,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
        Expanded(
          child: diffLoading
              ? const Center(child: CircularProgressIndicator())
              : DiffViewer.fromUnifiedDiff(
                  diffText: diffText,
                  filePath: filePath,
                  reloadDiff: reloadDiff,
                ),
        ),
      ],
    );
  }
}
