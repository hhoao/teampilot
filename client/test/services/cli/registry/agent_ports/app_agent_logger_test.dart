import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/ports.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_logger.dart';

void main() {
  test('AppAgentLogger satisfies the api AgentLogger port', () {
    const AgentLogger port = AppAgentLogger();
    expect(port.info, isNotNull);
    expect(port.warning, isNotNull);
  });
}
