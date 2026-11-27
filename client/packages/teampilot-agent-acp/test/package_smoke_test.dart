import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:test/test.dart';

void main() {
  test('package exports protocol-only ACP config', () {
    const config = AcpProtocolConfig(
      clientName: 'teampilot-test',
      clientVersion: '0.0.0',
      sessionCwd: '/work',
      authenticateMethodId: 'login',
    );

    expect(config.clientName, 'teampilot-test');
    expect(config.clientVersion, '0.0.0');
    expect(config.protocolVersion, 1);
    expect(config.sessionCwd, '/work');
    expect(config.additionalDirectories, isEmpty);
    expect(config.mcpServers, isEmpty);
    expect(config.sessionMeta, isEmpty);
    expect(config.authenticateMethodId, 'login');
    expect(config.requestTimeout, const Duration(seconds: 30));
    expect(config.promptTimeout, isNull);
    expect(config.suppressBootstrapUpdates, isTrue);
    expect(config.permissionTimeout, const Duration(hours: 24));
  });

  test('prompt timeout is opt-in and independent of request timeout', () {
    const defaultConfig = AcpProtocolConfig();
    const configured = AcpProtocolConfig(
      requestTimeout: Duration(seconds: 45),
      promptTimeout: Duration(seconds: 5),
    );

    expect(defaultConfig.promptTimeout, isNull);
    expect(configured.promptTimeout, const Duration(seconds: 5));
    expect(configured.requestTimeout, const Duration(seconds: 45));
    expect(configured, isNot(defaultConfig));
  });
}
