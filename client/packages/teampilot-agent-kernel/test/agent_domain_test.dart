import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('protocol transport pair is a value', () {
    const a = ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.sshExec,
    );
    const b = ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.sshExec,
    );

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(
        const ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPipe,
        ),
      ),
    );
  });

  test('metadata contains presentation data only', () {
    const metadata = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      fallbackIconKey: 'terminal',
      usageColor: 0xFF112233,
    );

    expect(metadata.displayName, 'Fake');
    expect(metadata.icon, 'fake.svg');
    expect(metadata.usageCategory, 'cli');
    expect(metadata.iconKey, 'fake');
    expect(metadata.fallbackIconKey, 'terminal');
    expect(metadata.usageColor, 0xFF112233);
  });

  test('metadata equality includes every presentation field', () {
    final a = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      fallbackIconKey: 'terminal',
      usageColor: 0xFF112233,
    );
    final b = AgentMetadata(
      displayName: 'Fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
      iconKey: 'fake',
      fallbackIconKey: 'terminal',
      usageColor: 0xFF112233,
    );

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(
      a,
      isNot(
        AgentMetadata(
          displayName: 'Fake',
          icon: 'fake.svg',
          usageCategory: 'cli',
          iconKey: 'fake',
          fallbackIconKey: 'sparkle',
          usageColor: 0xFF112233,
        ),
      ),
    );
  });
}
