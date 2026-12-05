import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_manifest.dart';

/// Complete ordered runtime view of one agent.
abstract interface class AgentDefinition {
  AgentId get id;
  AgentManifest get manifest;
  List<AgentCapability> get capabilities;
}
