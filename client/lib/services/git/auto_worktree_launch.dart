import '../../models/worktree_launch_status.dart';
import 'auto_worktree_plan.dart';
import 'git_worktree_service.dart';

class AutoWorktreeLaunchResult {
  const AutoWorktreeLaunchResult({
    required this.proceed,
    this.workingDirectory,
  });

  final bool proceed;
  final String? workingDirectory;
}

/// Creates the planned worktree after the chat exists and before the agent runs.
///
/// [add] may still throw: [GitWorktreeService.addLogged] does not swallow
/// `runInDirectory` failures. That throw is a failed row, not a proceed.
Future<AutoWorktreeLaunchResult> runAutoWorktreeBeforeLaunch({
  required bool enabled,
  required AutoWorktreePlan? plan,
  required String? fallbackDirectory,
  required Future<WorktreeAddLog> Function(AutoWorktreePlan plan) add,
  required void Function(WorktreeLaunchPhase phase, String log) onStatus,
  required bool Function() cancelled,
  Future<void> Function()? onCreated,
}) async {
  if (!enabled) {
    return AutoWorktreeLaunchResult(
      proceed: true,
      workingDirectory: fallbackDirectory,
    );
  }
  if (plan == null) {
    onStatus(WorktreeLaunchPhase.failed, '');
    return const AutoWorktreeLaunchResult(proceed: false);
  }
  if (cancelled()) {
    return const AutoWorktreeLaunchResult(proceed: false);
  }
  onStatus(WorktreeLaunchPhase.creating, '');
  final WorktreeAddLog added;
  try {
    added = await add(plan);
  } on Object catch (error) {
    onStatus(WorktreeLaunchPhase.failed, '$error');
    return const AutoWorktreeLaunchResult(proceed: false);
  }
  if (!added.ok) {
    onStatus(WorktreeLaunchPhase.failed, added.log);
    return const AutoWorktreeLaunchResult(proceed: false);
  }
  if (cancelled()) {
    return const AutoWorktreeLaunchResult(proceed: false);
  }
  onStatus(WorktreeLaunchPhase.created, added.log);
  final created = onCreated;
  if (created != null) await created();
  return AutoWorktreeLaunchResult(
    proceed: true,
    workingDirectory: plan.worktreePath,
  );
}

/// Enqueues the create connect that was skipped while [gate] ran.
///
/// A gate that does not proceed discards that connect and does not enqueue.
Future<bool> releaseDeferredConnectAfterAutoWorktreeGate({
  required AutoWorktreeLaunchResult gate,
  required String sessionId,
  required Future<void> Function(String sessionId) enqueue,
  required void Function(String sessionId) discard,
}) async {
  if (!gate.proceed) {
    discard(sessionId);
    return false;
  }
  await enqueue(sessionId);
  return true;
}
