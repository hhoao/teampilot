/// In-memory phase of an automatic worktree launch for one chat session.
enum WorktreeLaunchPhase { creating, created, failed }

/// Phase and captured log for one session's automatic worktree launch.
class WorktreeLaunchStatus {
  const WorktreeLaunchStatus({required this.phase, this.log = ''});

  final WorktreeLaunchPhase phase;
  final String log;
}
