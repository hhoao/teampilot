// client/test/models/team_config_cli_tool_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/agent_identity.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  test('AgentId has a gemini value that parses round-trip', () {
    expect(const AgentId('gemini').value, 'gemini');
    expect(tryDecodeAgentId('gemini'), const AgentId('gemini'));
    expect(tryDecodeAgentId('GEMINI'), const AgentId('gemini'));
    expect(tryDecodeAgentId('not a cli'), isNull);
  });

  test('AgentId has a codebuddy value that parses round-trip', () {
    expect(const AgentId('codebuddy').value, 'codebuddy');
    expect(tryDecodeAgentId('codebuddy'), const AgentId('codebuddy'));
    expect(tryDecodeAgentId('CodeBuddy'), const AgentId('codebuddy'));
  });

  test('AgentId has an antigravity value that parses round-trip', () {
    expect(const AgentId('antigravity').value, 'antigravity');
    expect(tryDecodeAgentId('antigravity'), const AgentId('antigravity'));
    expect(tryDecodeAgentId('Antigravity'), const AgentId('antigravity'));
  });

  test('AgentId has a qoder value that parses round-trip', () {
    expect(const AgentId('qoder').value, 'qoder');
    expect(tryDecodeAgentId('qoder'), const AgentId('qoder'));
    expect(tryDecodeAgentId('Qoder'), const AgentId('qoder'));
  });

  test('AgentId has a qoder-cn value that parses round-trip', () {
    expect(const AgentId('qoder-cn').value, 'qoder-cn');
    expect(tryDecodeAgentId('qoder-cn'), const AgentId('qoder-cn'));
    expect(tryDecodeAgentId('Qoder-CN'), const AgentId('qoder-cn'));
  });

  test('AgentId has a grok value that parses round-trip', () {
    expect(const AgentId('grok').value, 'grok');
    expect(tryDecodeAgentId('grok'), const AgentId('grok'));
    expect(tryDecodeAgentId('Grok'), const AgentId('grok'));
  });

  test('AgentId has a copilot value that parses round-trip', () {
    expect(const AgentId('copilot').value, 'copilot');
    expect(tryDecodeAgentId('copilot'), const AgentId('copilot'));
    expect(tryDecodeAgentId('Copilot'), const AgentId('copilot'));
  });

  test('AgentId has a doubao value that parses round-trip', () {
    expect(const AgentId('doubao').value, 'doubao');
    expect(tryDecodeAgentId('doubao'), const AgentId('doubao'));
    expect(tryDecodeAgentId('Doubao'), const AgentId('doubao'));
  });

  test('builtInAgentIds length is 13 with copilot and doubao', () {
    expect(AgentCatalog.instance.builtInIds.length, 13);
  });

  test('decoding a non-empty undecodable UI value trips the debug assert', () {
    expect(
      decodeRegisteredAgentId(AgentCatalog.instance, 'opencode'),
      const AgentId('opencode'),
    );
    expect(
      () => decodeRegisteredAgentId(AgentCatalog.instance, '!!'),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => decodeRegisteredAgentId(AgentCatalog.instance, 'future-agent'),
      throwsA(isA<AssertionError>()),
    );
    // Persisted data keeps its tolerant fallback for malformed values.
    expect(
      decodeAgentId('!!', fallback: kDefaultAgentId.value),
      kDefaultAgentId,
    );
  });
}
