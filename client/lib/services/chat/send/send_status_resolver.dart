import '../../../cubits/session/session_phase.dart';
import '../../../models/session_live_status.dart';
import 'send_state.dart';
import 'send_transaction.dart';

/// Resolves the single live footer status from send transactions plus the
/// session's connect/turn signals.
///
/// A failed head owns the pane (the transaction UI, not the footer, explains
/// the failure), so it resolves to [NoSessionLiveStatus]. Provisioning copy
/// always wins; otherwise an in-flight transaction shows Starting until the
/// turn actually runs.
SessionLiveStatus resolveSendStatus({
  required SendState sends,
  required SessionPhase phase,
  required String? provisioningLabel,
  required bool turnInProgress,
  required bool sessionHasLeases,
  required String? backgroundLabel,
}) {
  final head = sends.head;
  if (head != null) {
    if (head.phase == SendPhase.failed) {
      return const NoSessionLiveStatus();
    }
    // A failed worktree already owns a row of its own; the footer must not
    // claim the send is still starting underneath it.
    if (head.worktree.phase == SendWorktreePhase.failed) {
      return const NoSessionLiveStatus();
    }
  }
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) return SessionProvisioningStatus(provisioning);
  if (head != null && head.worktree.phase == SendWorktreePhase.creating) {
    return const SessionStartingStatus();
  }
  // Running only once the session really is running: `turnInProgress` also
  // covers submit/connect windows where the send is still starting.
  if (turnInProgress && phase.isRunning) return const SessionRunningStatus();
  if (head != null) return const SessionStartingStatus();
  if (sessionHasLeases) {
    final label = backgroundLabel?.trim() ?? '';
    return SessionBackgroundStatus(label.isEmpty ? null : label);
  }
  if (phase.isLaunching) return const SessionStartingStatus();
  return const NoSessionLiveStatus();
}
