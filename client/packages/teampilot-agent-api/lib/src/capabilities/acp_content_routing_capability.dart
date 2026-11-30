import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide AgentCapability, AgentFileSystem, AgentFileStat;

import '../agent_capability.dart';
import '../agent_ports.dart';

/// Optional ACP capability for adapters that multiplex parent and subagent
/// content onto one session update stream.
abstract interface class AcpContentRoutingCapability
    implements AgentCapability {
  AcpContentRouter? createContentRouter({
    required AgentFileSystem fs,
    required String sessionToolDir,
    required String sessionId,
    required String workingDirectory,
  });
}

/// Filters one live ACP event before it reaches the shared chat transcript.
///
/// Implementations may pass content through, drop child content, or emit
/// synthetic lifecycle events. Calls are serialized by the host and must retain
/// event order.
abstract interface class AcpContentRouter {
  Future<void> start();

  Future<List<AgentEvent>> route(AgentEvent event);

  Future<void> close();
}

typedef AcpContentRouterFactory =
    AcpContentRouter? Function({
      required String sessionToolDir,
      required String sessionId,
      required String workingDirectory,
    });
