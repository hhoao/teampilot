import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  final registry = AgentCatalog.instance;

  test('other hook writers use the claude-family payload', () {
    for (final cli in builtInAgentIds) {
      if (cli == const AgentId('cursor')) continue;
      final cap = registry.capability<HookCapability>(cli)!;
      expect(cap.pushesBusProtocol, isFalse, reason: 'cli=$cli');
      expect(
        jsonEncode(cap.sessionStartStdoutPayload(additionalContext: 'ctx')),
        '{"hookSpecificOutput":{"hookEventName":"SessionStart",'
        '"additionalContext":"ctx"}}',
        reason: 'cli=$cli',
      );
    }
  });
}
