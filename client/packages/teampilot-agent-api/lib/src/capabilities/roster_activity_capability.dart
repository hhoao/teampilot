import '../agent_capability.dart';

/// Reads a CLI's native team-roster activity (members[].isActive) from the
/// shared session config. Implemented by an agent package; consumed by the
/// app through the AgentRegistry — the app never imports the impl.
abstract interface class RosterActivityCapability implements AgentCapability {
  String rosterConfigPath({
    required String claudeConfigDir,
    required String cliTeamName,
  });

  /// `true` = working, `false` = idle. Missing member omitted (treat as idle).
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  });

  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  });
}
