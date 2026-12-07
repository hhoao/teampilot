import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Antigravity.
///
/// `home/.gemini/antigravity-acp/` holds the native ACP conversation store used
/// by `session/load` and must stay in the checkpoint.
final class AntigravityRewindExclude implements RewindExcludeCapability {
  const AntigravityRewindExclude();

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
    '_cacache',
    '.npm',
    'bin',
    'acp-usage.jsonl',
  };
}
