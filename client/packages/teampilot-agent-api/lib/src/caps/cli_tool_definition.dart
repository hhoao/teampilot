import 'package:teampilot_common/agent_id.dart';

import 'cli_capability.dart';

/// Legacy registry-facing definition of one CLI's capability set.
///
/// Lives here (not in the app) so an agent package can own its `tool.dart`
/// without importing the host. The host registry still consumes the same type:
/// [CliCapability] is an alias of `AgentCapability`, so package-owned
/// capabilities and contracts from this package stay assignable.
abstract interface class CliToolDefinition {
  AgentIdentityRef get id;
  bool get isLaunchSupported;

  /// Capabilities are ordered by semantic definition order.
  Iterable<CliCapability> get capabilities;
}
