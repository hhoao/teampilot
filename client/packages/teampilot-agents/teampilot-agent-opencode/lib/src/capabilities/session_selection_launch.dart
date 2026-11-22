import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class OpencodeSessionSelectionLaunch extends SessionSelectionArgProvider {
  const OpencodeSessionSelectionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildSessionSelectionArgs(
    CliLaunchContext context,
    SessionSelection selection,
  ) {
    if (selection.kind == SessionSelectionKind.fixed) {
      throw const CliLaunchCapabilityException(
        cli: AgentId('opencode'),
        contributionKey: 'opencode-session-selection',
        reason:
            'OpenCode supports selecting a resumable session but not fixed '
            'session ids.',
        exclusiveGroup: 'opencode-session-selection',
      );
    }

    return [
      CliLaunchArgContribution(
        key: 'opencode-session-selection',
        phase: LaunchArgPhase.session,
        exclusiveGroup: 'opencode-session-selection',
        args: ['--session', selection.id],
      ),
    ];
  }
}