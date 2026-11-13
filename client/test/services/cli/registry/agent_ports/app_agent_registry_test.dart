import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test(
    'AppAgentRegistry registers every generated agent with a complete context',
    () {
      final app = AppAgentRegistry();
      app.configureForTestWithNoopPorts();
      expect(app.registry.all.map((d) => d.id.value), contains('claude'));
      expect(
        app.capability<TerminalBehaviorCapability>('claude'),
        isA<TerminalBehaviorCapability>(),
      );
    },
  );
}
