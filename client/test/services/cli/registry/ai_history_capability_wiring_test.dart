import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

void main() {
  test('history capabilities expose toolResultEnricher', () {
    for (final cap in [
      const ClaudeAiHistoryCapability(),
      const FlashskyaiAiHistoryCapability(),
      const CursorAiHistoryCapability(),
      const CodexAiHistoryCapability(),
      const OpencodeAiHistoryCapability(),
    ]) {
      expect(cap.toolResultEnricher, isNotNull);
    }
    expect(
      const ClaudeAiHistoryCapability().toolResultEnricher,
      isA<ClaudeCompatibleToolResultEnricher>(),
    );
    expect(
      const FlashskyaiAiHistoryCapability().toolResultEnricher,
      isA<ClaudeCompatibleToolResultEnricher>(),
    );
    expect(
      const CursorAiHistoryCapability().toolResultEnricher,
      isA<CursorTerminalToolResultEnricher>(),
    );
    expect(
      const CodexAiHistoryCapability().toolResultEnricher,
      isA<NoOpToolResultEnricher>(),
    );
    expect(
      const OpencodeAiHistoryCapability().toolResultEnricher,
      isA<OpencodeToolOutputBackfillEnricher>(),
    );
  });

  test('Claude capability recognizes Workflow as a subagent tool', () {
    final cap = const ClaudeAiHistoryCapability();
    expect(cap.subagentToolNames, contains('workflow'));
    expect(cap.subagentToolNames, contains('agent'));
    expect(cap.subagentToolNames, contains('task'));
    expect(cap.subagentSideResolver, isA<ClaudeSideResolver>());
  });

  test('all launch CLIs expose AiHistoryCapability', () {
    final registry = AgentCatalog.instance;
    for (final cli in [
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('codex'),
      const AgentId('opencode'),
      const AgentId('cursor'),
    ]) {
      expect(
        registry.capability<AiHistoryCapability>(cli),
        isNotNull,
        reason: '$cli',
      );
    }
  });

  test(
    'every AgentIdentityRef registers non-empty resolvers via AiHistoryCapability',
    () {
      final registry = AgentCatalog.instance;
      for (final cli in builtInAgentIds) {
        final cap = registry.capability<AiHistoryCapability>(cli);
        expect(cap, isNotNull, reason: '$cli');
        expect(cap!.editResolver, isNotNull, reason: '$cli editResolver');
        expect(cap.fileResolver, isNotNull, reason: '$cli fileResolver');
        expect(cap.shellResolver, isNotNull, reason: '$cli shellResolver');
        expect(
          cap.categoryResolver,
          isNotNull,
          reason: '$cli categoryResolver',
        );
      }
    },
  );
}
