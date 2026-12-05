import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class FlashskyaiSessionSelectionLaunch
    extends SessionSelectionArgProvider {
  const FlashskyaiSessionSelectionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildSessionSelectionArgs(
    CliLaunchContext context,
    SessionSelection selection,
  ) {
    return [
      CliLaunchArgContribution(
        key: 'flashskyai-session-selection',
        phase: LaunchArgPhase.session,
        exclusiveGroup: 'flashskyai-session-selection',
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