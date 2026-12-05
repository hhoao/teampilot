import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class ClaudeSessionSelectionLaunch extends SessionSelectionArgProvider {
  const ClaudeSessionSelectionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildSessionSelectionArgs(
    CliLaunchContext context,
    SessionSelection selection,
  ) {
    return [
      CliLaunchArgContribution(
        key: 'claude-session-selection',
        phase: LaunchArgPhase.session,
        exclusiveGroup: 'claude-session-selection',
        args: [
          selection.kind == SessionSelectionKind.resume
              ? '--resume'
              : '--session-id',
          selection.id,
        ],
      ),
    ];
  }
}