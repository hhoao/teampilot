import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class CursorSessionSelectionLaunch extends SessionSelectionArgProvider {
  const CursorSessionSelectionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildSessionSelectionArgs(
    CliLaunchContext context,
    SessionSelection selection,
  ) {
    if (selection.kind == SessionSelectionKind.fixed) {
      throw const CliLaunchCapabilityException(
        cli: AgentId('cursor'),
        contributionKey: 'cursor-session-selection',
        reason: 'Cursor supports resuming a session but not fixed session ids.',
        exclusiveGroup: 'cursor-session-selection',
      );
    }

    return [
      CliLaunchArgContribution(
        key: 'cursor-session-selection',
        phase: LaunchArgPhase.session,
        exclusiveGroup: 'cursor-session-selection',
        args: ['--resume', selection.id],
      ),
    ];
  }
}