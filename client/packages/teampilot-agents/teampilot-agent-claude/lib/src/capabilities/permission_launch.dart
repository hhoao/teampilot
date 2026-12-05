import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class ClaudePermissionLaunch implements CliLaunchArgProvider {
  const ClaudePermissionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context) {
    final policy = context.launchSecurityPolicy;
    if (policy == LaunchSecurityPolicy.fullAccess) {
      return [
        CliLaunchArgContribution(
          key: 'claude-permission-dangerous',
          phase: LaunchArgPhase.security,
          exclusiveGroup: 'claude-permission-mode',
          args: ['--dangerously-skip-permissions'],
        ),
      ];
    }
    throw const CliLaunchCapabilityException(
      cli: AgentId('claude'),
      contributionKey: 'claude-permission',
      reason: 'Claude does not support this launch security policy tuple.',
      exclusiveGroup: 'claude-permission-mode',
    );
  }
}