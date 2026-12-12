import '../../services/diff/diff_model.dart';

/// Git operations available for the diff currently on screen.
///
/// A null callback means the action is not valid for this diff mode:
/// - unstaged/unversioned: stage file, discard file, stage hunk, revert hunk
/// - staged: unstage file, unstage hunk
/// - changes (HEAD diff): none
class DiffGitActions {
  const DiffGitActions({
    this.onStageFile,
    this.onUnstageFile,
    this.onDiscardFile,
    this.onStageHunk,
    this.onUnstageHunk,
    this.onRevertHunk,
    this.busy = false,
  });

  final Future<void> Function()? onStageFile;
  final Future<void> Function()? onUnstageFile;
  final Future<void> Function()? onDiscardFile;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onStageHunk;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onUnstageHunk;
  final Future<void> Function(DiffResult result, DiffBlock block)?
  onRevertHunk;

  /// True while a git mutation is in flight; the hunk rail disables itself.
  final bool busy;

  bool get hasHunkActions =>
      onStageHunk != null || onUnstageHunk != null || onRevertHunk != null;
}
