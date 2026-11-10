import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('CliTransport has pty and acp values', () {
    expect(CliTransport.values, [CliTransport.pty, CliTransport.acp]);
  });

  test('CliTransportCapability resolves default transport and flags', () {
    const both = CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    );
    expect(both.defaultTransport, CliTransport.acp);
    expect(both.acpOnly, isFalse);
    expect(both.canChooseTransport, isTrue);
    expect(both.supports(CliTransport.pty), isTrue);

    const acpOnly = CliTransportCapability(supported: {CliTransport.acp});
    expect(acpOnly.acpOnly, isTrue);
    expect(acpOnly.canChooseTransport, isFalse);

    const override = CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
      defaultTransport: CliTransport.pty,
    );
    expect(override.defaultTransport, CliTransport.pty);
  });

  test('CliTransportCapability is an AgentCapability', () {
    const cap = CliTransportCapability(supported: {CliTransport.acp});
    expect(cap, isA<AgentCapability>());
  });
}
