import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class CodexSessionSelectionLaunch extends SessionSelectionArgProvider {
  const CodexSessionSelectionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildSessionSelectionArgs(
    CliLaunchContext context,
    SessionSelection selection,
  ) {
    return [
      CliLaunchArgContribution(
        key: 'codex-session-selection',
        phase: LaunchArgPhase.command,
        exclusiveGroup: 'codex-session-selection',
        args: ['resume', selection.id],
      ),
    ];
  }
}
