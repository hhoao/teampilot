import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Runtime path segments that never enter a rewind checkpoint for FlashskyAI.
///
/// No FlashskyAI-specific telemetry directory has been observed yet; this
/// starts from the universal telemetry/cache baseline and can be extended once
/// its runtime layout is known.
final class FlashskyaiRewindExclude implements RewindExcludeCapability {
  const FlashskyaiRewindExclude();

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
