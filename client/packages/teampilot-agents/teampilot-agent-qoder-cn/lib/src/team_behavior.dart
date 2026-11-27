import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Qoder CN is ACP-only; team coordination still waits for a message before
/// auto-stopping a member, matching the global Qoder flavor.
final class QoderCnTeamBehavior implements TeamBehaviorCapability {
  const QoderCnTeamBehavior();

  @override
  bool get supportsNativeTeam => false;

  @override
  bool get longBlockingWaitForMessage => true;

  @override
  bool get supportsLocalStdioBridge => false;

  @override
  Set<String> get doneEventNames => const {'Stop', 'StopFailure'};

  @override
  bool get requiresPtyFallback => false;

  @override
  bool get usesDoorbellPush => false;

  @override
  bool get defaultForceWaitBeforeStop => false;

  @override
  bool get usesClaudeRoster => false;

  @override
  bool get usesShellActivity => false;

  @override
  MemberAgentPresetStyle? get agentPresetStyle => null;
}
