import 'package:flutter/material.dart';
import 'package:shared_ui/shared_ui.dart';

import '../../l10n/l10n_extensions.dart';
import '../../models/session_live_status.dart';
import '../../models/worktree_launch_status.dart';
import '../../widgets/session_working_spinner.dart';
import 'session_history_live_chrome.dart';

/// Key on the single tail live-status row (kept for existing finders).
const Key kSessionHistoryRunningFooterKey = ValueKey(
  'session-history-live-status',
);

/// Resolve every live-status source into exactly one status.
///
/// Precedence (most specific first) is the whole point: callers pass raw state,
/// and the transcript renders whatever this returns — one row, never an
/// overlap of "running" plus "starting task".
SessionLiveStatus resolveSessionLiveStatus({
  required SessionHistoryLiveChrome liveChrome,
  required String? provisioningLabel,
  required String? backgroundLabel,
  required WorktreeLaunchStatus? worktreeLaunch,
  required bool worktreeTaskLaunching,
  required bool pendingEdit,
}) {
  final provisioning = provisioningLabel?.trim() ?? '';
  if (provisioning.isNotEmpty) {
    return SessionProvisioningStatus(provisioning);
  }
  if (worktreeLaunch?.phase == WorktreeLaunchPhase.created &&
      worktreeTaskLaunching) {
    return const SessionStartingTaskStatus();
  }
  if (pendingEdit) {
    return const SessionRunningStatus();
  }
  final background = backgroundLabel?.trim() ?? '';
  return switch (liveChrome) {
    SessionHistoryLiveChrome.background => SessionBackgroundStatus(
      background.isEmpty ? null : background,
    ),
    SessionHistoryLiveChrome.starting => const SessionStartingStatus(),
    SessionHistoryLiveChrome.running => const SessionRunningStatus(),
    SessionHistoryLiveChrome.none => const NoSessionLiveStatus(),
  };
}

/// Renders the single tail live status.
class SessionLiveStatusRow extends StatelessWidget {
  const SessionLiveStatusRow({required this.status, super.key});

  final SessionLiveStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final Widget? content = switch (status) {
      NoSessionLiveStatus() => null,
      SessionStartingTaskStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.workspace.chatLandingStartingTask,
      ),
      SessionProvisioningStatus(:final label) => _row(
        context,
        marker: _spinner(scheme),
        label: label,
      ),
      SessionBackgroundStatus(:final label) => _row(
        context,
        marker: SessionBackgroundWorkMarker(
          size: 14,
          color: scheme.onSurfaceVariant,
        ),
        label: label == null
            ? l10n.session.historyBackgroundRunning
            : '${l10n.session.historyBackgroundRunning} · $label',
      ),
      SessionStartingStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyStarting,
      ),
      SessionRunningStatus() => _row(
        context,
        marker: _spinner(scheme),
        label: l10n.session.historyRunning,
      ),
    };
    return content ?? const SizedBox.shrink();
  }

  Widget _spinner(ColorScheme scheme) => TpIndeterminateSpinner(
    size: 14,
    strokeWidth: 1.5,
    symmetricGap: tpHollowLoaderGap,
    color: scheme.onSurfaceVariant,
  );

  Widget _row(
    BuildContext context, {
    required Widget marker,
    required String label,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        key: kSessionHistoryRunningFooterKey,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            marker,
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TpTextStyles.of(
                  context,
                ).smColored(scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
