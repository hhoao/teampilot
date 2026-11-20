import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';


final class FlashskyaiPermissionLaunch implements CliLaunchArgProvider {
  const FlashskyaiPermissionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context) {
    final policy = context.launchSecurityPolicy;
    if (policy == LaunchSecurityPolicy.fullAccess) {
      return [
        CliLaunchArgContribution(
          key: 'flashskyai-permission-dangerous',
          phase: LaunchArgPhase.security,
          exclusiveGroup: 'flashskyai-permission-mode',
          args: ['--dangerously-skip-permissions'],
        ),
      ];
    }
    throw const CliLaunchCapabilityException(
      cli: AgentId('flashskyai'),
      contributionKey: 'flashskyai-permission',
      reason: 'FlashskyAI does not support this launch security policy tuple.',
      exclusiveGroup: 'flashskyai-permission-mode',
    );
  }
}
