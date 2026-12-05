import 'package:teampilot_agent_api/teampilot_agent_api.dart';

final class CodexWorkspaceBaseInfo extends WorkspaceBaseInfoCapabilityBase {
  const CodexWorkspaceBaseInfo();

  @override
  Iterable<CliLaunchArgContribution> buildWorkspaceAccessArgs(
    CliLaunchContext context,
    WorkspaceAccess access,
  ) {
    final args = <String>[];
    final workingDirectory = access.workingDirectory;
    if (workingDirectory != null) {
      args.addAll(['--cd', workingDirectory]);
    }
    for (final directory in access.additionalDirectories) {
      args.addAll(['--add-dir', directory]);
    }

    return [
      CliLaunchArgContribution(
        key: 'codex-workspace-access',
        phase: LaunchArgPhase.workspace,
        args: args,
      ),
    ];
  }
}
