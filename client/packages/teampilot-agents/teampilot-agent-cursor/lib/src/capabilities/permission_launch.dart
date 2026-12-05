import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class CursorPermissionLaunch implements CliLaunchArgProvider {
  const CursorPermissionLaunch();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context) {
    final policy = context.launchSecurityPolicy;
    if (policy == LaunchSecurityPolicy.fullAccess) {
      return [
        CliLaunchArgContribution(
          key: 'cursor-permission-force',
          phase: LaunchArgPhase.security,
          exclusiveGroup: 'cursor-permission-mode',
          args: ['--force'],
        ),
      ];
    }

    throw const CliLaunchCapabilityException(
      cli: AgentId('cursor'),
      contributionKey: 'cursor-permission',
      reason: 'Cursor does not support this launch security policy tuple.',
      exclusiveGroup: 'cursor-permission-mode',
    );
  }
}