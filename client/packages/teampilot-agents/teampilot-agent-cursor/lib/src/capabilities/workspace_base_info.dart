import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class CursorWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const CursorWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) {
    final args = <String>[];
    final workingDirectory = access.workingDirectory;
    if (workingDirectory != null) {
      args.addAll(['--workspace', workingDirectory]);
    }
    for (final directory in access.additionalDirectories) {
      args.addAll(['--add-dir', directory]);
    }

    return [
      CliLaunchArgContribution(
        key: 'cursor-workspace-access',
        phase: LaunchArgPhase.workspace,
        args: args,
      ),
    ];
  }
}
