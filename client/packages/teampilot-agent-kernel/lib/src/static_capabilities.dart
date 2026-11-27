import 'agent_capability.dart';
import 'agent_protocol.dart';

final class StaticProtocolCapability implements ProtocolCapability {
  const StaticProtocolCapability(this.protocol);

  @override
  final AgentProtocol protocol;
}

final class StaticTransportCapability implements TransportCapability {
  StaticTransportCapability(Iterable<ProtocolTransportPair> supportedLaunches)
    : supportedLaunches = Set.unmodifiable(supportedLaunches);

  @override
  final Set<ProtocolTransportPair> supportedLaunches;
}
