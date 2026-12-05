import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

/// Per-agent declaration of the CLI's shared-cache mirror layout and remote
/// cache ownership. Replaces the app-side `WorkspaceCliCache.bindingFor` switch
/// (Spec 10.4). Empty [bindings] = no shared-cache mirror.
final class CacheLayoutCapability implements AgentCapability {
  const CacheLayoutCapability(
    this.bindings, {
    this.remoteDiscardPaths = const [],
  });

  /// Ordered cache bindings; declared as a const list on the agent definition.
  final List<CliCacheBinding> bindings;

  /// Paths relative to `cli-defaults/<tool>` that must be discarded from a
  /// remote work machine during reconciliation. These caches are local to each
  /// machine and must not be inherited by newly launched sessions.
  final List<String> remoteDiscardPaths;
}
