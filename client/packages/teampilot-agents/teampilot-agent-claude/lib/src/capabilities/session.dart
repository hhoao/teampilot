import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../team_roster_service.dart';

/// Claude session capability: noop lifecycle + standard CONFIG_DIR layout.
final class ClaudeCliSessionCapability extends NoopCliSessionCapability {
  const ClaudeCliSessionCapability();

  @override
  List<String> get configDirEnvKeys => const [
    'HOME',
    'USERPROFILE',
    'CLAUDE_CONFIG_DIR',
  ];

  @override
  SessionHookMaterializationPaths hookMaterializationPaths({
    required p.Context pathContext,
    required String memberToolDir,
    String? memberHome,
    TeamMemberConfig? member,
  }) {
    if (member != null && member.isValid) {
      return (
        hooksDir: pathContext.join(memberToolDir, 'hooks'),
        configPath: pathContext.join(
          memberToolDir,
          'settings',
          '${ClaudeTeamRosterService.safeClaudePathSegment(member.id)}.json',
        ),
      );
    }
    return super.hookMaterializationPaths(
      pathContext: pathContext,
      memberToolDir: memberToolDir,
      memberHome: memberHome,
      member: member,
    );
  }
}
