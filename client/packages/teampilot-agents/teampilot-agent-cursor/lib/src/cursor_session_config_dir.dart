import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'cursor_home_layout.dart';

/// Resolves the on-disk config root cursor-agent reads for a session.
///
/// Both standalone and mixed mode isolate cursor under a fake `$HOME`, so the
/// config root is always `<toolDir>/home/.cursor/` — cursor reads `~/.cursor/*`
/// from there. (`CURSOR_CONFIG_DIR` only relocates `cli-config.json`/`chats`,
/// NOT the `.cursor` data dir where plugins/MCP/skills live, so HOME isolation
/// is required for those to take effect.)
abstract final class CursorSessionConfigDir {
  CursorSessionConfigDir._();

  static const toolId = 'cursor';
  static const homeSegment = 'home';

  static String resolve(
    SessionRuntimePaths layout, {
    required String workspaceId,
    required String sessionId,
    String? memberId,
    String? teamId,
  }) {
    final trimmedMemberId = memberId?.trim() ?? '';
    final toolDir = layout.sessionRuntimeToolDir(
      workspaceId,
      sessionId,
      toolId,
      memberId: trimmedMemberId.isEmpty ? null : trimmedMemberId,
    );
    return layout.pathContext.join(
      toolDir,
      homeSegment,
      CursorHomeLayout.cursorDirName,
    );
  }

  /// Isolated fake `$HOME` for mixed-mode cursor (parent of `.cursor/`).
  ///
  /// Scoped to the TeamPilot session so chats do not leak across new sessions
  /// of the same roster member. Plugins and MCP materialize under this tree.
  static String mixedHomeRoot(
    SessionRuntimePaths layout, {
    required String workspaceId,
    required String sessionId,
    required String memberId,
  }) {
    return layout.pathContext.join(
      layout.sessionRuntimeToolDir(
        workspaceId,
        sessionId,
        toolId,
        memberId: memberId.trim(),
      ),
      homeSegment,
    );
  }
}
