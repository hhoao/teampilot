import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test('every supported CLI exposes a HeadlessCapability', () {
    final registry = AgentCatalog.instance;
    for (final cli in [
      const AgentId('claude'),
      const AgentId('codex'),
      const AgentId('cursor'),
      const AgentId('opencode'),
      const AgentId('flashskyai'),
      const AgentId('antigravity'),
      const AgentId('grok'),
    ]) {
      final cap = registry.capability<HeadlessCapability>(cli);
      expect(cap, isNotNull, reason: '${cli.value} missing HeadlessCapability');
      expect(cap!.isSupported, isTrue);
    }
  });
}
