import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/capabilities/session_usage_capability.dart';
import 'package:teampilot/services/cli/registry/cli_tool_registry.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('local transcript CLIs register usage extraction', () {
    final registry = CliToolRegistry.builtIn();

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
    final registry = CliToolRegistry.builtIn();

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
