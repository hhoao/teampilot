import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/catalog/catalog_mcp_constants.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

import 'cli_test_profile.dart';

void main() {
  test(
    'supportsNativeTeam derives from AgentCapabilityCatalog for all five CLIs',
    () {
      final registry = AgentCatalog.instance;
      for (final tool in builtInAgentIds) {
        final profile = CliTestProfiles.forTool(tool);
        expect(
          profile.supportsNativeTeam,
          registry.supportsNativeTeam(tool),
          reason: '${tool.value} native flag must match registry',
        );
      }
      expect(
        CliTestProfiles.forTool(const AgentId('claude')).supportsNativeTeam,
        isTrue,
      );
      expect(
        CliTestProfiles.forTool(const AgentId('flashskyai')).supportsNativeTeam,
        isTrue,
      );
      expect(
        CliTestProfiles.forTool(const AgentId('codex')).supportsNativeTeam,
        isFalse,
      );
      expect(
        CliTestProfiles.forTool(const AgentId('opencode')).supportsNativeTeam,
        isFalse,
      );
      expect(
        CliTestProfiles.forTool(const AgentId('cursor')).supportsNativeTeam,
        isFalse,
      );
    },
  );

  test('wires match matrix plan for each CLI', () {
    expect(
      CliTestProfiles.forTool(const AgentId('claude')).wire,
      CliTestWire.anthropic,
    );
    expect(
      CliTestProfiles.forTool(const AgentId('flashskyai')).wire,
      CliTestWire.openaiChat,
    );
    expect(
      CliTestProfiles.forTool(const AgentId('flashskyai')).providerType,
      'openai',
    );
    expect(
      CliTestProfiles.forTool(const AgentId('codex')).wire,
      CliTestWire.openaiResponses,
    );
    expect(
      CliTestProfiles.forTool(const AgentId('opencode')).wire,
      CliTestWire.openaiChat,
    );
    expect(
      CliTestProfiles.forTool(const AgentId('cursor')).wire,
      CliTestWire.cursor,
    );
  });

  test('busStyle is doorbell only for cursor', () {
    expect(
      CliTestProfiles.forTool(const AgentId('cursor')).busStyle,
      CliTestBusStyle.doorbell,
    );
    for (final tool in [
      const AgentId('claude'),
      const AgentId('flashskyai'),
      const AgentId('codex'),
      const AgentId('opencode'),
    ]) {
      expect(
        CliTestProfiles.forTool(tool).busStyle,
        CliTestBusStyle.longWait,
        reason: '${tool.value} should long-wait on TeamBus',
      );
    }
  });

  test('claude toolName maps teambus, catalog, and native refs', () {
    final profile = CliTestProfiles.forTool(const AgentId('claude'));
    expect(
      profile.toolName('teambus.send_message'),
      'mcp__${teammateBusMcpServerName}__send_message',
    );
    expect(
      profile.toolName('catalog.search_skills'),
      'mcp__${catalogMcpServerName}__search_skills',
    );
    expect(
      profile.toolName('catalog.create_skill'),
      'mcp__${catalogMcpServerName}__create_skill',
    );
    expect(profile.toolName('native.TeamCreate'), 'TeamCreate');
  });

  test('flashskyai toolName uses mcp__ teambus mapping', () {
    expect(
      CliTestProfiles.forTool(
        const AgentId('flashskyai'),
      ).toolName('teambus.wait_for_message'),
      'mcp__${teammateBusMcpServerName}__wait_for_message',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('flashskyai'),
      ).toolName('catalog.search_skills'),
      'mcp__${catalogMcpServerName}__search_skills',
    );
  });

  test('codex toolName maps teambus refs to namespaced Responses wire', () {
    final server = teammateBusMcpServerName.replaceAll('-', '_');
    expect(
      CliTestProfiles.forTool(
        const AgentId('codex'),
      ).toolName('teambus.list_teammates'),
      'mcp__$server::list_teammates',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('codex'),
      ).toolName('teambus.wait_for_message'),
      'mcp__$server::wait_for_message',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('codex'),
      ).toolName('catalog.create_skill'),
      'mcp__$catalogMcpServerName::create_skill',
    );
  });

  test('opencode toolName maps teambus refs to server_tool keys', () {
    expect(
      CliTestProfiles.forTool(
        const AgentId('opencode'),
      ).toolName('teambus.send_message'),
      '${teammateBusMcpServerName}_send_message',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('opencode'),
      ).toolName('teambus.wait_for_message'),
      '${teammateBusMcpServerName}_wait_for_message',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('opencode'),
      ).toolName('catalog.search_skills'),
      '${catalogMcpServerName}_search_skills',
    );
  });

  test('cursor toolName uses short MCP names', () {
    expect(
      CliTestProfiles.forTool(
        const AgentId('cursor'),
      ).toolName('teambus.read_messages'),
      'read_messages',
    );
    expect(
      CliTestProfiles.forTool(
        const AgentId('cursor'),
      ).toolName('catalog.create_skill'),
      'create_skill',
    );
  });

  test('cursor gatewayRedirectNotes records Task 15 BLOCKED spike', () {
    final notes = CliTestProfiles.forTool(
      const AgentId('cursor'),
    ).gatewayRedirectNotes;
    expect(notes, contains('BLOCKED'));
    expect(notes, contains('agent-cli-local'));
    expect(notes, contains('localAgentRuntime'));
    expect(notes, isNot(contains('TODO(Task 15)')));
  });

  test('assistantVisibleMarkers are simple recipe MARK_A*', () {
    for (final tool in builtInAgentIds) {
      expect(CliTestProfiles.forTool(tool).assistantVisibleMarkers, [
        'MARK_A1',
        'MARK_A2',
        'MARK_A3',
      ]);
    }
  });
}
