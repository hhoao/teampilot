import 'package:teampilot_common/agent_id.dart';
import 'cli_capability.dart';

abstract interface class CliToolDefinition {
  AgentIdentityRef get id;
  bool get isLaunchSupported;

  /// Capabilities are ordered by semantic definition order.
  Iterable<CliCapability> get capabilities;
}
