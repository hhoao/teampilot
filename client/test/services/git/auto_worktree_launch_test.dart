import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/worktree_launch_status.dart';
import 'package:teampilot/services/git/auto_worktree_launch.dart';
import 'package:teampilot/services/git/auto_worktree_plan.dart';
import 'package:teampilot/services/git/git_worktree_service.dart';

void main() {
  const plan = AutoWorktreePlan(
    mainRepoPath: '/repo',
    baseOid: 'abc',
    branch: 'wt-abcdef',
    worktreePath: '/tp/worktrees/teampilot/wt-abcdef',
  );

  test('failure does not proceed and reports the git log', () async {
    final phases = <WorktreeLaunchPhase>[];
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (_) async => const WorktreeAddLog(ok: false, log: 'fatal'),
      onStatus: (phase, log) {
        phases.add(phase);
        if (phase == WorktreeLaunchPhase.failed) expect(log, 'fatal');
      },
      cancelled: () => false,
    );
    expect(result.proceed, isFalse);
    expect(phases, [WorktreeLaunchPhase.creating, WorktreeLaunchPhase.failed]);
  });

  test('stop after a successful add does not proceed', () async {
    var calls = 0;
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (_) async {
        calls++;
        return const WorktreeAddLog(ok: true, log: 'created');
      },
      onStatus: (_, _) {},
      cancelled: () => calls > 0,
    );
    expect(result.proceed, isFalse);
  });

  test('success proceeds with the planned directory', () async {
    var created = false;
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (p) async {
        expect(p.branch, 'wt-abcdef');
        return const WorktreeAddLog(ok: true, log: 'ok');
      },
      onStatus: (phase, _) {
        if (phase == WorktreeLaunchPhase.created) created = true;
      },
      cancelled: () => false,
    );
    expect(created, isTrue);
    expect(result.proceed, isTrue);
    expect(result.workingDirectory, plan.worktreePath);
  });

  test('add throwing is a failed launch and does not proceed', () async {
    var created = false;
    final phases = <WorktreeLaunchPhase>[];
    final result = await runAutoWorktreeBeforeLaunch(
      enabled: true,
      plan: plan,
      fallbackDirectory: '/repo',
      add: (_) async => throw StateError('runInDirectory'),
      onStatus: (phase, log) {
        phases.add(phase);
        if (phase == WorktreeLaunchPhase.failed) {
          expect(log, contains('runInDirectory'));
        }
      },
      cancelled: () => false,
      onCreated: () async {
        created = true;
      },
    );
    expect(result.proceed, isFalse);
    expect(created, isFalse);
    expect(phases, [WorktreeLaunchPhase.creating, WorktreeLaunchPhase.failed]);
  });
}
