import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('AgentCapabilityCatalog exposes full-screen behavior for opencode', () {
    final behavior = AgentCatalog.instance
        .capability<TerminalBehaviorCapability>(const AgentId('opencode'));

    expect(behavior, isNotNull);
    expect(behavior!.usesFullScreenInput, isTrue);
  });
}
