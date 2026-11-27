import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('local transcript CLIs register usage extraction', () {
    final registry = AgentCatalog.instance;

    expect(
      registry.capability<SessionUsageCapability>(const AgentId('claude')),
      isNotNull,
    );
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('codex')),
      isNotNull,
    );
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('opencode')),
      isNotNull,
    );
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('gemini')),
      isNotNull,
    );
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('codebuddy')),
      isNotNull,
    );
  });

  test('clis without transcript extraction stay null', () {
    final registry = AgentCatalog.instance;

    // Cursor uses the dashboard import path instead of a session parser.
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('cursor')),
      isNull,
    );
    expect(
      registry.capability<SessionUsageCapability>(const AgentId('flashskyai')),
      isNull,
    );
  });
}
