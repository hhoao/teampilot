import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Grok workspace access.
///
/// The primary workspace is the process cwd (set by the ACP launch builder).
/// Additional directories are communicated through the workspace prompt
/// section inherited from [WorkspaceBaseInfoCapabilityBase].
final class GrokWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const GrokWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) => const [];
}
