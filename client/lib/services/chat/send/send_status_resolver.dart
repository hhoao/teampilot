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
  if (head != null && head.phase == SendPhase.failed) {
    return const NoSessionLiveStatus();
  }
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) return SessionProvisioningStatus(provisioning);
  if (head != null && head.worktree.phase == SendWorktreePhase.creating) {
    return const SessionStartingStatus();
  }
  if (turnInProgress) return const SessionRunningStatus();
  if (head != null) return const SessionStartingStatus();
  if (sessionHasLeases) {
    final label = backgroundLabel?.trim() ?? '';
    return SessionBackgroundStatus(label.isEmpty ? null : label);
  }
  if (phase.isLaunching) return const SessionStartingStatus();
  return const NoSessionLiveStatus();
}
