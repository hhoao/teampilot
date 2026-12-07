import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Claude Code.
///
/// `projects/` is Claude's native session store used by `session/load` and must
/// stay in the checkpoint.
final class ClaudeRewindExclude implements RewindExcludeCapability {
  const ClaudeRewindExclude();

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
    'jobs',
    'backups',
    'paste-cache',
    'plans',
    'prompts',
    'settings',
    'history.jsonl',
  };
}
