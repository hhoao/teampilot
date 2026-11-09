import 'package:teampilot_common/teampilot_common.dart';

import 'agent_capability.dart';
import 'agent_metadata.dart';
import 'agent_ui_factory.dart';

abstract interface class AgentDefinition {
  AgentId get id;
  Iterable<AgentCapability> get capabilities;
  AgentMetadata get metadata;
  AgentUiFactory get ui;
}
