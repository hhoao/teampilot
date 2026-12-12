import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:shared_ui/shared_ui.dart';

import '../../cubits/editor_cubit.dart';
import '../../cubits/file_tree_cubit.dart';
import '../../cubits/git_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../models/diff_identity.dart';
import '../../models/git_status.dart';
import '../../services/diff/diff_model.dart';
import '../../services/file_tree/workspace_file_tree_store.dart';
import '../../services/io/file_path_actions.dart';
import '../../services/io/filesystem.dart';
import '../../services/storage/runtime_context.dart';
import '../../services/workbench/open_workspace_terminal_at_path.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import '../../services/workspace/workspace_tools_scope.dart';
import '../../theme/workspace_surface_layers.dart';
import '../../widgets/app_toast/app_toast.dart';
import '../../widgets/diff/diff_context_menu.dart';
import '../../widgets/diff/diff_git_actions.dart';
import '../../widgets/diff/diff_toolbar.dart';
import '../../widgets/diff/diff_viewer.dart';
import '../../widgets/file_tree/file_path_operations.dart';
import '../../widgets/workbench/file_diff_surface_toggle.dart';

/// Center-pane git diff for one path + staged|unstaged|changes.
class DiffEditorSurface extends StatefulWidget {
  const DiffEditorSurface({
    required this.workspaceId,
    required this.diffKey,
    super.key,
  });

  final String workspaceId;
  final String diffKey;

  @override
  State<DiffEditorSurface> createState() => _DiffEditorSurfaceState();
}

class _DiffEditorSurfaceState extends State<DiffEditorSurface> {
  String? _boundDiffText;
  bool _gitBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncWritableBind());
  }

  @override
  void didUpdateWidget(DiffEditorSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.diffKey != widget.diffKey ||
        oldWidget.workspaceId != widget.workspaceId) {
      _boundDiffText = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncWritableBind());
    }
  }

  Future<void> _syncWritableBind() async {
    if (!mounted) return;
    final editor = context.read<EditorCubit>();
    final tab = editor.state
        .bucket(widget.workspaceId)
        .openDiffs[widget.diffKey];
    if (tab == null || !tab.writable) return;

    final diskText = await editor.readWorkingTreeText(tab.absolutePath);
    if (!mounted) return;

    await editor.bindWritableDiff(
      workspaceId: widget.workspaceId,
      diffKey: widget.diffKey,
      absolutePath: tab.absolutePath,
      lastLoadedCanonical: diskText,
      onWorkingTreeWritten: editor.onWorkingTreeWrittenFor(widget.diffKey),
    );
    if (!mounted) return;
    setState(() => _boundDiffText = tab.diffText);
  }

  void _scheduleWritableBindIfNeeded(DiffTabState tab) {
    if (!tab.writable) return;
    if (tab.diffText == _boundDiffText) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncWritableBind());
  }

  Future<void> _applyHunk(DiffResult result, DiffBlock block) async {
    final editor = context.read<EditorCubit>();
    var discardDirty = false;
    if (editor.isDiffDirty(widget.diffKey)) {
      final confirmed = await _confirmDiscardDiffEdits(context);
      if (!confirmed || !mounted) return;
      discardDirty = true;
    }
    await editor.applyDiffHunk(
      workspaceId: widget.workspaceId,
      diffKey: widget.diffKey,
      result: result,
      block: block,
      discardDirtyIfNeeded: discardDirty,
    );
  }

  ({GitCubit git, RuntimeContext workContext, String targetId})? _gitContext(
    DiffTabState tab,
  ) {
    final scope = WorkspaceToolsScope.maybeOf(context);
    if (scope == null) return null;
    return resolveScmDiffContext(context, tab.absolutePath);
  }

  DiffGitActions _actionsFor(DiffTabState tab) {
    final identity = tab.identity;
    if (identity is! ScmDiffIdentity) return const DiffGitActions();
    final resolved = _gitContext(tab);
    if (resolved == null) return const DiffGitActions();
    final mode = identity.mode;
    final ctx = resolved.workContext.filesystem.pathContext;
    final relative = scmRelativePathFor(
      tab.absolutePath,
      resolved.git.state.repoRoot,
      ctx,
    );
    if (relative.isEmpty) return const DiffGitActions();

    Future<void> run(
      Future<bool> Function() op,
      String Function() failure,
    ) async {
      setState(() => _gitBusy = true);
      try {
        final ok = await op();
        if (!ok && mounted) {
          // Read the message after the mutation published its error.
          AppToast.show(
            context,
            message: failure(),
            variant: TpToastVariant.error,
          );
        }
      } finally {
        if (mounted) setState(() => _gitBusy = false);
      }
      if (!mounted) return;
      await context.read<EditorCubit>().retryDiffReload(
        widget.workspaceId,
        widget.diffKey,
      );
    }

    Future<void> stageHunk(DiffResult result, DiffBlock block) => run(
      () => resolved.git.stageHunk(relative, result, block),
      () => context.l10n.git.stageFailed(
        error: resolved.git.state.errorMessage ?? '',
      ),
    );
    Future<void> unstageHunk(DiffResult result, DiffBlock block) => run(
      () => resolved.git.unstageHunk(relative, result, block),
      () => context.l10n.git.unstageFailed(
        error: resolved.git.state.errorMessage ?? '',
      ),
    );
    Future<void> revertHunk(DiffResult result, DiffBlock block) async {
      final editor = context.read<EditorCubit>();
      var discardDirty = false;
      if (editor.isDiffDirty(widget.diffKey)) {
        final confirmed = await _confirmDiscardDiffEdits(context);
        if (!confirmed || !mounted) return;
        discardDirty = true;
      }
      await editor.applyDiffHunk(
        workspaceId: widget.workspaceId,
        diffKey: widget.diffKey,
        result: result,
        block: block,
        discardDirtyIfNeeded: discardDirty,
      );
    }

    return switch (mode) {
      ScmDiffMode.staged => DiffGitActions(
        busy: _gitBusy,
        onUnstageFile: () => run(
          () => resolved.git.unstageFile(
            _changeFor(relative, staged: true),
          ),
          () => context.l10n.git.unstageFailed(
            error: resolved.git.state.errorMessage ?? '',
          ),
        ),
        onUnstageHunk: unstageHunk,
      ),
      ScmDiffMode.unstaged || ScmDiffMode.unversioned => DiffGitActions(
        busy: _gitBusy,
        onStageFile: () => run(
          () => resolved.git.stageFile(
            _changeFor(relative, staged: false),
          ),
          () => context.l10n.git.stageFailed(
            error: resolved.git.state.errorMessage ?? '',
          ),
        ),
        onDiscardFile: () async {
          final confirmed = await _confirmDiscardFile(context, relative);
          if (!confirmed || !mounted) return;
          await run(
            () async {
              await resolved.git.discard(
                _changeFor(
                  relative,
                  staged: false,
                  untracked: mode == ScmDiffMode.unversioned,
                ),
              );
              return true;
            },
            () => context.l10n.git.discardFailed(
              error: resolved.git.state.errorMessage ?? '',
            ),
          );
          if (!mounted) return;
          await context.read<EditorCubit>().discardDiffEdits(
            widget.workspaceId,
            widget.diffKey,
          );
        },
        onStageHunk: stageHunk,
        onRevertHunk: revertHunk,
      ),
      ScmDiffMode.changes => const DiffGitActions(),
    };
  }

  GitFileChange _changeFor(
    String relativePath, {
    required bool staged,
    bool untracked = false,
  }) => GitFileChange(
    path: relativePath,
    kind: untracked ? GitChangeKind.untracked : GitChangeKind.modified,
    staged: staged,
  );

  FileTreeCubit _fileTreeCubit(DiffTabState tab) {
    final resolved = _gitContext(tab)!;
    return context.read<WorkspaceFileTreeStore>().cubitFor(
      widget.workspaceId,
      targetId: resolved.targetId,
      fs: resolved.workContext.filesystem,
    );
  }

  Future<void> _revealPath(
    ({GitCubit git, RuntimeContext workContext, String targetId}) resolved,
    String absolutePath,
  ) => FilePathActions.revealInFileManager(
    targetPath: absolutePath,
    isDirectory: false,
    remoteFileManagerActions:
        resolved.workContext.mode != StorageBackendMode.native,
    workContext: resolved.workContext,
  );

  Future<void> _openTerminal(
    ({GitCubit git, RuntimeContext workContext, String targetId}) resolved,
    String absolutePath,
  ) async {
    final dir = resolved.workContext.filesystem.pathContext.dirname(
      absolutePath,
    );
    final ok = await openWorkspaceTerminalAtPath(
      context: context,
      workspaceId: widget.workspaceId,
      targetPath: dir,
      isDirectory: true,
    );
    if (!mounted || ok) return;
    AppToast.show(
      context,
      message: context.l10n.fileTree.openInTerminalFailed,
      variant: TpToastVariant.error,
    );
  }

  Future<void> _deleteFile(DiffTabState tab) async {
    final cubit = _fileTreeCubit(tab);
    await confirmDeletePath(
      context,
      cubit: cubit,
      targetPath: tab.absolutePath,
      targetName: p.basename(tab.absolutePath),
    );
    if (!mounted) return;
    FsStat stat;
    try {
      stat = await cubit.fs.stat(tab.absolutePath);
    } catch (_) {
      return;
    }
    if (stat.exists) return;
    if (!mounted) return;
    context.read<EditorCubit>().closeDiffsForPath(
      widget.workspaceId,
      tab.absolutePath,
    );
  }

  void _onDiffEditorSnackbar(String? code) {
    if (code == null || !mounted) return;
    final l10n = context.l10n;
    final message = l10n.diffEditorSnackbarMessage(code);
    if (message == null) return;

    final editor = context.read<EditorCubit>();
    if (code == 'diffReloadAfterSaveFailed') {
      AppToast.show(
        context,
        message: message,
        variant: TpToastVariant.warning,
        action: TpToastAction(
          label: l10n.session.historyRetry,
          onPressed: () => unawaited(
            editor.retryDiffReload(widget.workspaceId, widget.diffKey),
          ),
        ),
      );
    } else {
      AppToast.show(context, message: message);
    }
    editor.clearSnackbarMessage();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<EditorCubit, EditorState>(
      listenWhen: (previous, next) =>
          previous.snackbarMessage != next.snackbarMessage &&
          next.snackbarMessage != null &&
          isDiffEditorSurfaceSnackbar(next.snackbarMessage!),
      listener: (context, state) =>
          _onDiffEditorSnackbar(state.snackbarMessage),
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final tab = context.select<EditorCubit, DiffTabState?>(
      (c) => c.state.bucket(widget.workspaceId).openDiffs[widget.diffKey],
    );
    final cs = Theme.of(context).colorScheme;
    if (tab == null) {
      return ColoredBox(
        // Same plane as file preview / floating chrome ([ColorScheme.surface]).
        color: cs.workspaceCardChrome(WorkspacePageChrome.workspace),
        child: Center(child: Text(context.l10n.diff.noChanges)),
      );
    }

    _scheduleWritableBindIfNeeded(tab);

    final stagedLabel = tab.staged ? ' (staged)' : '';
    final reload = context.read<EditorCubit>().diffReloadFor(widget.diffKey);
    final isWritable = tab.writable;
    final canonicalText = context.select<EditorCubit, String?>(
      (c) => c.diffCanonicalFor(widget.diffKey),
    );
    final isDirty = context.select<EditorCubit, bool>(
      (c) => c.isDiffDirty(widget.diffKey),
    );
    final gitActions = _actionsFor(tab);
    final resolved = _gitContext(tab);
    final relativeForMenu = resolved == null
        ? tab.absolutePath
        : scmRelativePathFor(
            tab.absolutePath,
            resolved.git.state.repoRoot,
            resolved.workContext.filesystem.pathContext,
          );

    return ColoredBox(
      color: cs.workspaceCardChrome(WorkspacePageChrome.workspace),
      child: DiffViewer.fromUnifiedDiff(
        // Stable per tab: a reload replaces diffText, and keying on it would
        // remount the viewer and reset the toolbar toggles (show-all flipped
        // itself back on after one click). The viewer adopts new rows in
        // didUpdateWidget instead.
        key: ValueKey(widget.diffKey),
        title: '${tab.title}$stagedLabel',
        diffText: tab.diffText,
        filePath: tab.absolutePath,
        initialMode: isWritable
            ? DiffViewMode.sideBySide
            : DiffViewMode.unified,
        initialFullContext: isWritable,
        writable: isWritable,
        canonicalText: canonicalText ?? '',
        isDirty: isWritable && isDirty,
        gitActions: gitActions,
        onSecondaryTapDown: resolved == null
            ? null
            : (details, textActions) => unawaited(
                DiffContextMenu.show(
                  context: context,
                  tapDetails: details,
                  absolutePath: tab.absolutePath,
                  relativePath: relativeForMenu,
                  actions: gitActions,
                  onCopy: textActions.copy,
                  onSelectAll: textActions.selectAll,
                  onOpenFile: () => unawaited(
                    context.read<WorkbenchEditorOpener>().openFile(
                      widget.workspaceId,
                      tab.absolutePath,
                      fs: resolved.workContext.filesystem,
                    ),
                  ),
                  onRename: () => unawaited(
                    promptRenamePath(
                      context,
                      cubit: _fileTreeCubit(tab),
                      path: tab.absolutePath,
                      currentName: p.basename(tab.absolutePath),
                    ),
                  ),
                  onDelete: () => unawaited(_deleteFile(tab)),
                  onOpenInFileManager: () => unawaited(
                    _revealPath(resolved, tab.absolutePath),
                  ),
                  onOpenInTerminal: () => unawaited(
                    _openTerminal(resolved, tab.absolutePath),
                  ),
                ),
              ),
        onSave: isWritable
            ? () => unawaited(
                context.read<EditorCubit>().saveDiffWorkingTree(
                  widget.workspaceId,
                  widget.diffKey,
                ),
              )
            : null,
        onCanonicalChanged: isWritable
            ? (text) => context.read<EditorCubit>().updateDiffCanonical(
                widget.diffKey,
                text,
              )
            : null,
        onApplyHunk: isWritable ? _applyHunk : null,
        reloadDiff: reload == null
            ? null
            : (ignoreWhitespace, fullContext) async {
                final editor = context.read<EditorCubit>();
                final next = await reload(ignoreWhitespace, fullContext);
                if (next == null || !context.mounted) return next;
                editor.updateDiffText(widget.workspaceId, widget.diffKey, next);
                return next;
              },
        onSwitchToFile: () {
          unawaited(
            switchFileDiffSurface(
              context: context,
              workspaceId: widget.workspaceId,
              absolutePath: tab.absolutePath,
              target: FileDiffSurfaceMode.file,
            ),
          );
        },
      ),
    );
  }
}

Future<bool> _confirmDiscardFile(
  BuildContext context,
  String path,
) async {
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
            title: l10n.git.confirmDiscardFileTitle,
            onClose: () => Navigator.of(ctx).pop(false),
          ),
          const SizedBox(height: 16),
          Text(l10n.git.confirmDiscardFileBody(path: path)),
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
  return ok == true;
}

Future<bool> _confirmDiscardDiffEdits(BuildContext context) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => TpDialog(
      maxWidth: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TpDialogHeader(title: l10n.diff.discardEditsApplyTitle),
          const SizedBox(height: 12),
          Text(l10n.diff.discardEditsApplyBody),
          TpDialogActions(
            children: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.editor.discard),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  return confirmed == true;
}
