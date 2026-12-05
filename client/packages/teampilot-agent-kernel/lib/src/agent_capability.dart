import 'agent_protocol.dart';

/// Marker for capabilities exposed by an agent definition.
abstract interface class AgentCapability {}

/// Declares one interaction protocol implemented by the agent.
abstract interface class ProtocolCapability implements AgentCapability {
  AgentProtocol get protocol;
}

/// Declares the legal protocol/transport combinations for the agent.
abstract interface class TransportCapability implements AgentCapability {
  Set<ProtocolTransportPair> get supportedLaunches;
}
