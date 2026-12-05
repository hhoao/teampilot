import 'dart:math' as math;

import '../../models/git_worktree.dart';
import 'worktree_branch_options.dart';

/// Branch and path chosen before `git worktree add` runs.
class AutoWorktreePlan {
  const AutoWorktreePlan({
    required this.mainRepoPath,
    required this.baseOid,
    required this.branch,
    required this.worktreePath,
  });

  final String mainRepoPath;
  final String baseOid;
  final String branch;
  final String worktreePath;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AutoWorktreePlan &&
          other.mainRepoPath == mainRepoPath &&
          other.baseOid == baseOid &&
          other.branch == branch &&
          other.worktreePath == worktreePath;

  @override
  int get hashCode => Object.hash(mainRepoPath, baseOid, branch, worktreePath);
}

/// Plans a new `wt-` branch from the first worktree.
///
/// Returns null when [worktrees] is empty or the first head is empty.
/// [random] is forwarded once to [randomWorktreeBranchName].
AutoWorktreePlan? planAutoWorktree({
  required List<GitWorktree> worktrees,
  required String repoName,
  required String Function({required String repoName, required String branch})
  layout,
  math.Random? random,
}) {
  if (worktrees.isEmpty) return null;
  final baseOid = worktrees.first.head;
  if (baseOid.isEmpty) return null;
  final branch = randomWorktreeBranchName([
    for (final worktree in worktrees) worktree.path,
  ], random: random);
  return AutoWorktreePlan(
    mainRepoPath: worktrees.first.path,
    baseOid: baseOid,
    branch: branch,
    worktreePath: layout(repoName: repoName, branch: branch),
  );
}
