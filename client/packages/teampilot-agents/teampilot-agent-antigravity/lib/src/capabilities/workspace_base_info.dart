import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Antigravity workspace access.
///
/// ACP launches with the workspace as the process cwd, so no directory flag is
/// contributed. The workspace prompt section (same-host extra dirs and remote
/// folders) is inherited from [WorkspaceBaseInfoCapabilityBase].
final class AntigravityWorkspaceBaseInfo
    extends WorkspaceBaseInfoCapabilityBase {
  const AntigravityWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) => const [];
}
