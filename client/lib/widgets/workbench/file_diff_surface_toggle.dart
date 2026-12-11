import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;

import '../../cubits/git_cubit.dart';
import '../../l10n/l10n_extensions.dart';
import '../../services/git/git_repo_store.dart';
import '../../services/storage/runtime_context.dart';
import '../../services/workbench/workbench_editor_opener.dart';
import '../../services/workspace/workspace_tools_scope.dart';
import 'package:shared_ui/shared_ui.dart';

/// Which surface the center pane is showing for a path.
enum FileDiffSurfaceMode { file, diff }

/// Compact File | Diff pill (Orca Edit | Changes), right-aligned in toolbars.
class FileDiffSurfaceToggle extends StatelessWidget {
  const FileDiffSurfaceToggle({
    required this.mode,
    required this.onModeChanged,
    this.enabled = true,
    super.key,
  });

  final FileDiffSurfaceMode mode;
  final ValueChanged<FileDiffSurfaceMode> onModeChanged;
  final bool enabled;

  static const double _size = TpIconButton.kCompactSize;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final color = cs.tpIconMuted;
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Container(
        height: _size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cs.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Segment(
              icon: Icons.description_outlined,
              tooltip: l10n.file.diffToggleFile,
              selected: mode == FileDiffSurfaceMode.file,
              color: color,
              onTap: enabled
                  ? () => onModeChanged(FileDiffSurfaceMode.file)
                  : null,
            ),
            Container(width: 1, height: 14, color: cs.outlineVariant),
            _Segment(
              icon: Icons.difference_outlined,
              tooltip: l10n.file.diffToggleDiff,
              selected: mode == FileDiffSurfaceMode.diff,
              color: color,
              onTap: enabled
                  ? () => onModeChanged(FileDiffSurfaceMode.diff)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TpHover(
        backgroundColor: selected
            ? cs.onSurface.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.zero,
        width: 30,
        height: FileDiffSurfaceToggle._size,
        hoverColor: color.withValues(alpha: 0.12),
        splashColor: color.withValues(alpha: 0.2),
        onTap: onTap,
        child: Center(
          child: Icon(icon, size: context.tpIconSizes.sm, color: color),
        ),
      ),
    );
  }
}

/// Repo-relative, `/`-separated path for [absolutePath] under [repoRoot], or an
/// empty string when the path is the root itself or outside the repo.
String scmRelativePathFor(
  String absolutePath,
  String repoRoot,
  p.Context pathContext,
) {
  final normalized = pathContext.normalize(absolutePath);
  final root = pathContext.normalize(repoRoot);
  if (normalized == root) return '';
  if (!pathContext.isWithin(root, normalized)) return '';
  return p.posix.joinAll(
    pathContext.split(pathContext.relative(normalized, from: root)),
  );
}

/// Resolves which repo cubit and work-plane target own [absolutePath], using
/// the deepest workspace root that contains it.
({GitCubit git, RuntimeContext workContext, String targetId})?
resolveScmDiffContext(BuildContext context, String absolutePath) {
  final scope = WorkspaceToolsScope.maybeOf(context);
  if (scope == null) return null;
  WorkspaceTargetSlice? bestSlice;
  String? bestRoot;
  var bestLen = -1;
  for (final slice in scope.targetSlices) {
    final ctx = slice.tools.context.filesystem.pathContext;
    for (final root in slice.roots) {
      final normalized = ctx.normalize(absolutePath);
      final nRoot = ctx.normalize(root);
      if ((normalized == nRoot || ctx.isWithin(nRoot, normalized)) &&
          nRoot.length > bestLen) {
        bestSlice = slice;
        bestRoot = root;
        bestLen = nRoot.length;
      }
    }
  }
  if (bestSlice == null || bestRoot == null) return null;
  final workContext = bestSlice.tools.context;
  final git = context.read<GitRepoStore>().cubitFor(
    bestRoot,
    workContext: workContext,
  );
  return (git: git, workContext: workContext, targetId: bestSlice.targetId);
}

/// Resolves the [GitCubit] whose repo root contains [absolutePath], if any.
GitCubit? gitCubitForAbsolutePath(BuildContext context, String absolutePath) =>
    resolveScmDiffContext(context, absolutePath)?.git;

/// Switches the center pane between file edit and uncommitted (HEAD) diff.
///
/// Returns true when the requested surface was opened; an unversioned path (no
/// containing git root) returns false so callers can fall back to the file.
Future<bool> switchFileDiffSurface({
  required BuildContext context,
  required String workspaceId,
  required String absolutePath,
  required FileDiffSurfaceMode target,
}) async {
  final opener = context.read<WorkbenchEditorOpener>();
  if (target == FileDiffSurfaceMode.file) {
    await opener.openFile(workspaceId, absolutePath, preview: true);
    return true;
  }
  final resolved = resolveScmDiffContext(context, absolutePath);
  if (resolved == null) return false;
  final root = resolved.git.state.repoRoot;
  final relative = scmRelativePathFor(
    absolutePath,
    root,
    resolved.workContext.filesystem.pathContext,
  );
  if (relative.isEmpty) return false;
  await opener.openChangesDiff(
    workspaceId: workspaceId,
    absolutePath: absolutePath,
    title: p.basename(absolutePath),
    loadDiff: ({ignoreWhitespace = false, fullContext = false}) =>
        resolved.git.diffAgainstHead(
          relative,
          ignoreWhitespace: ignoreWhitespace,
          fullContext: fullContext,
        ),
  );
  return true;
}
