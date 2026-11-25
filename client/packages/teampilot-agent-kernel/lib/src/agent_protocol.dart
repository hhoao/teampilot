/// Interaction protocol spoken by an agent process.
enum AgentProtocol { acp, tui, headless }

/// Byte channel used to reach the agent process.
enum ExecutionTransport { localPipe, localPty, sshExec, sshPty, wsl, container }

/// One legal protocol/transport combination.
final class ProtocolTransportPair {
  const ProtocolTransportPair({
    required this.protocol,
    required this.transport,
  });

  final AgentProtocol protocol;
  final ExecutionTransport transport;

  @override
  bool operator ==(Object other) =>
      other is ProtocolTransportPair &&
      other.protocol == protocol &&
      other.transport == transport;

  @override
  int get hashCode => Object.hash(protocol, transport);
}
