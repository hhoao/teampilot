import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cursor_session_config_dir.dart';
import '../provider/cursor_workspace_trust_provisioner.dart';

final class CursorWorkspaceTrustCapability implements WorkspaceTrustCapability {
  const CursorWorkspaceTrustCapability();

  @override
  Future<void> provisionWorkspace(WorkspaceTrustContext context) async {
    final fs = context.fs;
    final configRoot = context.configRoot.trim();
    if (configRoot.isEmpty) return;
    final homeRoot = fs.pathContext.join(
      configRoot,
      CursorSessionConfigDir.homeSegment,
    );
    final workspacePaths = <String>{};
    for (final directory in context.directories) {
      workspacePaths.addAll(
        await agentCollectTrustedProjectKeys(
          fs: fs,
          usesPosixPaths: context.usesPosixPaths,
          directories: [directory],
        ),
      );
    }
    final writer = CursorWorkspaceTrustProvisioner(
      fs: fs,
      usesPosixPaths: context.usesPosixPaths,
    );
    await writer.provision(homeRoot: homeRoot, workspacePaths: workspacePaths);
  }
}
