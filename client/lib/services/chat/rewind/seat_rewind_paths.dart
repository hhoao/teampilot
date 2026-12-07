import 'package:teampilot/services/acp/acp_session_files.dart';

/// Mixed-seat rewind is implemented but deliberately not exposed yet.
/// Flip this when team-session branching ships; every entry point reads it.
const bool kMixedSeatRewindEnabled = false;

enum SeatRewindKind { personalAcp, mixedAcp, personalPty, mixedPty }

/// Directory names that never enter a rewind checkpoint when an agent does not
/// declare its own [RewindExcludeCapability].
///
/// Each built-in agent owns its exact list in its package; this is only the
/// fallback for third-party agents. `logs` / `traces` / `file-history` /
/// `shell-snapshots` are agent-side telemetry and undo state, not the work a
/// turn produced.
const defaultRewindExcludeNames = {
  'plugins',
  'skills',
  'node_modules',
  'cache',
  'logs',
  'traces',
  'file-history',
  'shell-snapshots',
};

/// One canonical target for a seat, so the checkpoint writers and the UI
/// reader agree on the kind/tool/member triple.
SeatRewindTarget resolveSeatRewindTarget({
  required bool personal,
  required bool acp,
  required String tool,
  String? memberId,
  Set<String> excludeNames = defaultRewindExcludeNames,
}) {
  return SeatRewindTarget(
    kind: acp
        ? (personal ? SeatRewindKind.personalAcp : SeatRewindKind.mixedAcp)
        : (personal ? SeatRewindKind.personalPty : SeatRewindKind.mixedPty),
    tool: tool,
    memberId: personal ? null : memberId,
    excludeNames: excludeNames,
  );
}

final class SeatRewindTarget {
  const SeatRewindTarget({
    required this.kind,
    required this.tool,
    this.memberId,
    this.excludeNames = defaultRewindExcludeNames,
  });

  final SeatRewindKind kind;
  final String tool;
  final String? memberId;

  /// Path segments excluded for this seat, resolved from the agent's
  /// [RewindExcludeCapability]. Falls back to [defaultRewindExcludeNames].
  final Set<String> excludeNames;

  bool get _personal =>
      kind == SeatRewindKind.personalAcp || kind == SeatRewindKind.personalPty;

  bool get _acp =>
      kind == SeatRewindKind.personalAcp || kind == SeatRewindKind.mixedAcp;

  String get seatKey => _personal ? 'personal' : memberId!.trim();

  String get _toolDirPrefix => _personal ? tool : '${memberId!.trim()}/$tool';

  /// Repo-relative paths that `git add` / checkout may touch.
  List<String> get includedPrefixes {
    final prefixes = <String>[_toolDirPrefix];
    if (_acp) {
      prefixes.add(
        acpTranscriptFileName(memberId: memberId, personal: _personal),
      );
      prefixes.add(
        acpAgentSessionFileName(memberId: memberId, personal: _personal),
      );
    }
    return prefixes;
  }

  bool includes(String repoRelativePath) {
    for (final prefix in includedPrefixes) {
      if (repoRelativePath == prefix ||
          repoRelativePath.startsWith('$prefix/')) {
        return true;
      }
    }
    return false;
  }

  bool isExcluded(String repoRelativePath) {
    for (final segment in repoRelativePath.split('/')) {
      if (excludeNames.contains(segment)) {
        return true;
      }
    }
    return false;
  }
}
