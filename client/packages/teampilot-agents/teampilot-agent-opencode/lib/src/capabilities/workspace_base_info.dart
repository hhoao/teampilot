import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class OpencodeWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const OpencodeWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildLaunchArgs(CliLaunchContext context) {
    return const [];
  }

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) => const [];
}
