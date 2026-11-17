// client/test/models/team_config_cli_tool_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  test('AgentIdentityRef has a gemini value that parses round-trip', () {
    expect(const AgentId('gemini').value, 'gemini');
    expect(tryDecodeAgentId('gemini'), const AgentId('gemini'));
    expect(tryDecodeAgentId('GEMINI'), const AgentId('gemini'));
    expect(tryDecodeAgentId('not a cli'), isNull);
  });

  test('AgentIdentityRef has a codebuddy value that parses round-trip', () {
    expect(const AgentId('codebuddy').value, 'codebuddy');
    expect(tryDecodeAgentId('codebuddy'), const AgentId('codebuddy'));
    expect(tryDecodeAgentId('CodeBuddy'), const AgentId('codebuddy'));
  });

  test('AgentIdentityRef has an antigravity value that parses round-trip', () {
    expect(const AgentId('antigravity').value, 'antigravity');
    expect(tryDecodeAgentId('antigravity'), const AgentId('antigravity'));
    expect(tryDecodeAgentId('Antigravity'), const AgentId('antigravity'));
  });

  test('AgentIdentityRef has a qoder value that parses round-trip', () {
    expect(const AgentId('qoder').value, 'qoder');
    expect(tryDecodeAgentId('qoder'), const AgentId('qoder'));
    expect(tryDecodeAgentId('Qoder'), const AgentId('qoder'));
  });

  test('AgentIdentityRef has a qoder-cn value that parses round-trip', () {
    expect(const AgentId('qoder-cn').value, 'qoder-cn');
    expect(tryDecodeAgentId('qoder-cn'), const AgentId('qoder-cn'));
    expect(tryDecodeAgentId('Qoder-CN'), const AgentId('qoder-cn'));
  });

  test('AgentIdentityRef has a grok value that parses round-trip', () {
    expect(const AgentId('grok').value, 'grok');
    expect(tryDecodeAgentId('grok'), const AgentId('grok'));
    expect(tryDecodeAgentId('Grok'), const AgentId('grok'));
  });

  test('builtInAgentIds length is 11 after adding grok', () {
    expect(builtInAgentIds.length, 11);
  });

  test('decoding a non-empty undecodable UI value trips the debug assert', () {
    expect(decodeRegisteredAgentId('opencode'), const AgentId('opencode'));
    expect(() => decodeRegisteredAgentId('!!'), throwsA(isA<AssertionError>()));
    expect(
      () => decodeRegisteredAgentId('future-agent'),
      throwsA(isA<AssertionError>()),
    );
    // Persisted data keeps its tolerant fallback for malformed values.
    expect(
      decodeAgentId('!!', fallback: kDefaultAgentId.value),
      kDefaultAgentId,
    );
  });
}
