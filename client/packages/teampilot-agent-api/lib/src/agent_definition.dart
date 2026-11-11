import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_metadata.dart';
import 'agent_ui_factory.dart';

abstract interface class AgentDefinition {
  AgentId get id;

  /// The capability set this agent provides. Enumerated **exactly once**, at
  /// registration (`AgentRegistry.register`); the resulting list is
  /// snapshotted and never refreshed. Implementations must keep this cheap to
  /// build, side-effect-light (no timers/subscriptions fired on construction),
  /// and stable for the registry's lifetime — a capability set that needs to
  /// change must re-register rather than rely on this getter.
  Iterable<AgentCapability> get capabilities;

  AgentMetadata get metadata;
  AgentUiFactory get ui;
}
