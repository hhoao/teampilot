/// The single live status shown at the tail of a session transcript.
///
/// Every status source (turn chrome, remote provisioning, background work,
/// worktree task start, optimistic edit resend) is resolved into exactly one of
/// these, so the transcript never needs two status render paths and never shows
/// two overlapping live states.
sealed class SessionLiveStatus {
  const SessionLiveStatus();

  /// Content fingerprint for the transcript block cache.
  String get identity;
}

/// Nothing is live; the transcript has no tail status.
final class NoSessionLiveStatus extends SessionLiveStatus {
  const NoSessionLiveStatus();

  @override
  String get identity => 'none';
}

/// The created worktree's task is still connecting.
final class SessionStartingTaskStatus extends SessionLiveStatus {
  const SessionStartingTaskStatus();

  @override
  String get identity => 'starting-task';
}

/// A remote environment is provisioning; [label] is the host-provided text.
final class SessionProvisioningStatus extends SessionLiveStatus {
  const SessionProvisioningStatus(this.label);

  final String label;

  @override
  String get identity => 'provisioning:$label';
}

/// Out-of-turn background work; [label] names the task when known.
final class SessionBackgroundStatus extends SessionLiveStatus {
  const SessionBackgroundStatus(this.label);

  final String? label;

  @override
  String get identity => 'background:${label ?? ''}';
}

/// The foreground turn is starting.
final class SessionStartingStatus extends SessionLiveStatus {
  const SessionStartingStatus();

  @override
  String get identity => 'starting';
}

/// The foreground turn is running.
final class SessionRunningStatus extends SessionLiveStatus {
  const SessionRunningStatus();

  @override
  String get identity => 'running';
}
