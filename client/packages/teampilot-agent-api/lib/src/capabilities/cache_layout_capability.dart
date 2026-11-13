import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

/// Per-agent declaration of the CLI's shared-cache mirror layout. Replaces the
/// app-side `WorkspaceCliCache.bindingFor` switch (Spec 10.4). Empty = no
/// shared-cache mirror.
final class CacheLayoutCapability implements AgentCapability {
  const CacheLayoutCapability(this.bindings);

  /// Ordered cache bindings; declared as a const list on the agent definition.
  final List<CliCacheBinding> bindings;
}
