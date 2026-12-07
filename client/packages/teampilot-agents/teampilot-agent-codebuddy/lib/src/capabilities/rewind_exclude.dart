import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for CodeBuddy.
///
/// `projects/` is CodeBuddy's native session store used by `session/load` and
/// must stay in the checkpoint.
final class CodebuddyRewindExclude implements RewindExcludeCapability {
  const CodebuddyRewindExclude();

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
    'local_storage',
    'blobs',
    'tasks',
    'diagnostics',
  };
}
