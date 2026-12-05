import 'package:teampilot_common/teampilot_common.dart';

import '../agent_capability.dart';

abstract interface class AgentAttentionPolicy implements AgentCapability {
  const AgentAttentionPolicy();

  @override
  AgentId get id;

  AgentStatusEvent transform(
    AgentStatusEvent? previous,
    AgentStatusEvent event,
  ) => event;

  bool shouldKeepWaiting(AgentStatusEvent? previous, AgentStatusEvent event) =>
      false;
}
