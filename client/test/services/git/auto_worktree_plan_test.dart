import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/git_worktree.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';

void main() {
  GitWorktree wt(
    String path,
    String head, {
    String branch = 'refs/heads/main',
  }) {
    return GitWorktree(
      path: path,
      branch: branch,
      head: head,
      isBare: false,
      isMainWorktree: path == '/repo',
    );
  }

  test('plans wt- branch from the main worktree HEAD', () {
    final plan = planAutoWorktree(
      worktrees: [
        wt('/repo', 'abcdef1234567890'),
        wt('/wt/feature', '1111111111111111', branch: 'refs/heads/feature'),
      ],
      repoName: 'teampilot',
      layout: ({required String repoName, required String branch}) =>
          '/tp/worktrees/$repoName/$branch',
      random: Random(1),
    );
    expect(plan, isNotNull);
    expect(plan!.mainRepoPath, '/repo');
    expect(plan.baseOid, 'abcdef1234567890');
    expect(plan.branch, startsWith('wt-'));
    expect(plan.branch, hasLength(9));
    expect(plan.worktreePath, '/tp/worktrees/teampilot/${plan.branch}');
  });

  test('returns null without a HEAD', () {
    expect(
      planAutoWorktree(
        worktrees: [wt('/repo', '')],
        repoName: 'teampilot',
        layout: ({required String repoName, required String branch}) => branch,
      ),
      isNull,
    );
  });

  test('returns null when there are no worktrees', () {
    expect(
      planAutoWorktree(
        worktrees: const [],
        repoName: 'teampilot',
        layout: ({required String repoName, required String branch}) => branch,
      ),
      isNull,
    );
  });
}
