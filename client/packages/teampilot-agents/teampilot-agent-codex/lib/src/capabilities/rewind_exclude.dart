import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Codex.
///
/// `sessions/` and `session_index.jsonl` are Codex's native session store used
/// by `session/load` and must stay in the checkpoint. The SQLite log/history
/// databases are telemetry and are excluded by exact file name.
final class CodexRewindExclude implements RewindExcludeCapability {
  const CodexRewindExclude();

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
    // Codex spells the shell snapshot dir with an underscore.
    'shell_snapshots',
    'logs_2.sqlite',
    'logs_2.sqlite-wal',
    'logs_2.sqlite-shm',
    'thread_history_1.sqlite',
    'thread_history_1.sqlite-wal',
    'state_5.sqlite',
    'state_5.sqlite-wal',
    'queue_1.sqlite',
    'queue_1.sqlite-wal',
    'queue_1.sqlite-shm',
    'goals_1.sqlite',
    'goals_1.sqlite-wal',
    'memories_1.sqlite',
    'models_cache.json',
    'version.json',
    'tmp',
    'thread-writer-locks',
    'mcp-oauth-locks',
  };
}
