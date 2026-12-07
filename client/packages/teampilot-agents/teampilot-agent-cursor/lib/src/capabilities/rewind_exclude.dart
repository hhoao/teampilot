import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Cursor.
///
/// Cursor keeps its state under `home/.cursor/`. `acp-sessions/` is the native
/// ACP session store used by `session/load` and must stay in the checkpoint.
/// `chats/` and `projects/` are intentionally left in until a restore test
/// proves they are safe to drop.
final class CursorRewindExclude implements RewindExcludeCapability {
  const CursorRewindExclude();

  @override
  Set<String> get excludeNames => const {
    'plugins',
    'skills',
    'node_modules',
    'cache',
    'logs',
    'traces',
    'file-history',
    'shell-snapshots',
    'ai-tracking',
    'statsig-cache.json',
    'skills-cursor',
  };
}
