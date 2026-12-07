import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for Doubao.
///
/// `doubao-transcript.jsonl` is Doubao's native conversation store and must
/// stay in the checkpoint.
final class DoubaoRewindExclude implements RewindExcludeCapability {
  const DoubaoRewindExclude();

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
  };
}
