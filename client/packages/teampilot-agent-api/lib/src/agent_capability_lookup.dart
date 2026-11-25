import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_definition.dart';

/// Read-only agent definition and capability lookup.
abstract interface class AgentCapabilityLookup {
  AgentDefinition? tryGet(AgentId id);

  T? capability<T extends AgentCapability>(AgentId id);

  Iterable<T> capabilitiesOf<T>(AgentId id);

  Iterable<AgentDefinition> withCapability<T extends AgentCapability>();
}
