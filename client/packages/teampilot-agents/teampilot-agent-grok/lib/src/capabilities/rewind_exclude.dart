import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Grok.
///
/// `sessions/` is Grok's native session store used by `session/load` and must
/// stay in the checkpoint, as do agent memory (`memory-v2`) and `worktrees.db`.
final class GrokRewindExclude implements RewindExcludeCapability {
  const GrokRewindExclude();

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
    'bundled',
    'vendor',
    'docs',
    'memtrace',
    'settings_cache.json',
    'models_cache.json',
    'installed-plugins',
    'experiments_remote_opt_out',
    'README.md',
  };
}
