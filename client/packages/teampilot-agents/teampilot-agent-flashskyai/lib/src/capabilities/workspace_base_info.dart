import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class FlashskyaiWorkspaceBaseInfo
    extends WorkspaceBaseInfoCapabilityBase {
  const FlashskyaiWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) {
    final args = <String>[];
    final workingDirectory = access.workingDirectory;
    if (workingDirectory != null) {
      args.addAll(['--dir', workingDirectory]);
    }
    for (final directory in access.additionalDirectories) {
      args.addAll(['--add-dir', directory]);
    }
    return [
      CliLaunchArgContribution(
        key: 'flashskyai-workspace-access',
        phase: LaunchArgPhase.workspace,
        args: args,
      ),
    ];
  }
}
