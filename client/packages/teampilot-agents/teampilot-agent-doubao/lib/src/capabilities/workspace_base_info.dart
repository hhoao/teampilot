import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// The workspace is the process cwd. `-C` is added by the ACP adapter.
final class DoubaoWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const DoubaoWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) => const [];
}
