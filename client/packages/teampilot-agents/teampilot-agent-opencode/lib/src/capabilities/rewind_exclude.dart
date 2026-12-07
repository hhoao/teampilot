import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for OpenCode.
///
/// `opencode.db` (and its `-wal`) is OpenCode's native session store used by
/// `session/load` and must stay in the checkpoint; only the transient `-shm`
/// and undo snapshots are excluded.
final class OpencodeRewindExclude implements RewindExcludeCapability {
  const OpencodeRewindExclude();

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
    'log',
    'snapshot',
    'opencode.db-shm',
  };
}
