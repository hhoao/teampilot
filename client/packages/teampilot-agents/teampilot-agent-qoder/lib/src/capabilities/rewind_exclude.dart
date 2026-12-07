import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Qoder and
/// Qoder CN.
///
/// `projects/` is Qoder's native session store used by `session/load` and must
/// stay in the checkpoint.
final class QoderRewindExclude implements RewindExcludeCapability {
  const QoderRewindExclude();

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
    'tmp',
    'sites',
    'security-resources',
    'host-actions',
    'umid-cache.json',
    'skill-usage.json',
  };
}
