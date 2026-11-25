import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_metadata.dart';
import 'agent_ui_factory.dart';

abstract interface class AgentDefinition {
  AgentId get id;

  /// The capability set this agent provides. Enumerated **exactly once**, when
  /// an `AgentRegistry` is constructed with `AgentRegistry.fromDefinitions`;
  /// the resulting list is snapshotted and never refreshed. Implementations
  /// must keep this cheap to build, side-effect-light (no timers/subscriptions
  /// fired on construction), and stable for the registry's lifetime. Changing
  /// capabilities requires constructing a new `AgentRegistry` from updated
  /// definitions.
  Iterable<AgentCapability> get capabilities;

  AgentMetadata get metadata;
  AgentUiFactory get ui;
}
