import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('static protocol capability exposes its protocol', () {
    const capability = StaticProtocolCapability(AgentProtocol.acp);

    expect(capability.protocol, AgentProtocol.acp);
  });

  test('static transport capability snapshots launch pairs', () {
    final launches = [
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    ];
    final capability = StaticTransportCapability(launches);

    launches.clear();

    expect(capability.supportedLaunches, hasLength(1));
    expect(
      capability.supportedLaunches.single,
      const ProtocolTransportPair(
        protocol: AgentProtocol.acp,
        transport: ExecutionTransport.localPipe,
      ),
    );
    expect(
      () => capability.supportedLaunches.add(
        const ProtocolTransportPair(
          protocol: AgentProtocol.tui,
          transport: ExecutionTransport.localPty,
        ),
      ),
      throwsUnsupportedError,
    );
  });
}
