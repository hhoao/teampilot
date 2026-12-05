import 'package:teampilot_common/teampilot_common.dart' show AgentId;

import 'agent_capability.dart';
import 'agent_error.dart';

/// Immutable host service graph available to descriptor construction.
abstract interface class AgentHostServices {
  bool supports(Type port);
}

extension AgentHostServicesAccess on AgentHostServices {
  T require<T extends AgentHostServices>() {
    if (this is T) return this as T;
    throw AgentConfigurationException('Required host port $T is not available');
  }
}

/// Supplies host-owned capabilities without coupling descriptors to host types.
abstract interface class AgentCapabilitySource implements AgentHostServices {
  List<AgentCapability> capabilitiesFor(AgentId id);
}
