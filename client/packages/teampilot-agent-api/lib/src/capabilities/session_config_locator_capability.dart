import 'package:teampilot_common/agent_id.dart';

import '../agent_capability.dart';
import '../models/member_path_codec.dart';
import '../models/team_config.dart';
import '../storage/runtime_layout.dart';

/// Owns session CONFIG_DIR lookup and the environment keys that expose it.
///
/// Layout and mixed/native member placement are CLI policy. Host services use
/// this capability rather than encoding either rule for a specific CLI.
abstract interface class SessionConfigLocatorCapability
    implements AgentCapability {
  /// Environment keys in lookup priority order.
  List<String> get configDirEnvKeys;

  String sessionConfigDir(
    RuntimeLayout layout,
    AgentId tool, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  });

  /// Member path segment for a team mode, or null for a shared session dir.
  String? sessionMemberPathSegment({
    required TeamMode teamMode,
    required String memberId,
  });
}

/// Neutral environment lookup for session locators.
extension SessionConfigLocatorCapabilityX on SessionConfigLocatorCapability {
  /// Resolves the session config directory from a launch environment.
  String? configDirFromEnvironment(Map<String, String> environment) {
    for (final key in configDirEnvKeys) {
      final value = environment[key]?.trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return null;
  }
}
