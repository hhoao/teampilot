import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cursor_session_config_dir.dart';
import '../cursor_windows_home_junction.dart';

/// Removes Cursor's out-of-tree physical runtime homes before their canonical
/// workspace/session tree is deleted. Windows junctions must never be followed
/// by a recursive delete of the canonical tree.
final class CursorSessionCleanupCapability implements SessionCleanupCapability {
  const CursorSessionCleanupCapability();

  @override
  bool get preventsTreeDeletionOnFailure => true;

  // The shared-cache mirrors are regenerable; the conversation store under
  // `home/.cursor/chats` is durable and must never be declared here.
  @override
  List<String> get disposableLogPaths => const [];

  @override
  List<String> get disposableCachePaths => const [
    'home/.cursor/plugins/cache',
    'home/.cursor/statsig-cache.json',
  ];

  @override
  List<String> get protectedRuntimePaths => const [];

  @override
  Future<void> cleanup(SessionCleanupContext context) async {
    if (!Platform.isWindows) return;
    final fs = context.fs;
    if (context.kind == SessionCleanupKind.workspace) {
      await CursorWindowsHomeJunction.removeLinkedPhysicalHomesUnder(
        fs: fs,
        scanRoot: context.scanRoot,
      );
      return;
    }
    final sessionId = context.sessionId;
    if (sessionId == null || sessionId.trim().isEmpty) return;
    final toolDir = context.layout.sessionRuntimeToolDir(
      context.workspaceId,
      sessionId,
      CursorSessionConfigDir.toolId,
    );
    await CursorWindowsHomeJunction.removeLinkedPhysicalHome(
      fs: fs,
      canonicalHome: fs.pathContext.join(
        toolDir,
        CursorSessionConfigDir.homeSegment,
      ),
    );
  }
}
