import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/mcp.dart';
import 'package:teampilot_agent_copilot/src/prompt.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  test('mcp-config.json lists stdio servers under mcpServers', () async {
    final plan = await const CopilotMcpCapability().planConfig(
      fs: InMemoryFilesystem(),
      configDir: '/cfg',
      servers: const [
        StdioMcpServer(name: 'bus', command: 'echo', args: ['hi']),
      ],
    );
    final text = plan.blobs.map((blob) => utf8.decode(blob.bytes)).join('\n');
    expect(
      plan.operations.map((op) => op.id).join('\n'),
      contains('mcp-config.json'),
    );
    expect(text, contains('mcpServers'));
    expect(text, contains('bus'));
    expect(text, contains('echo'));
  });

  test('app credentials are not copied into the seat', () async {
    expect(
      await const CopilotMcpCapability().planAppCredentials(
        fs: InMemoryFilesystem(),
        appConfigDir: '/app',
        sessionConfigDir: '/seat',
      ),
      isNull,
    );
  });

  test('prompt file name and empty plan without paths', () async {
    const cap = CopilotPromptCapability();
    expect(cap.providerId, 'copilot');
    expect(CopilotPromptCapability.contextFileName, 'copilot-instructions.md');
    expect(
      await cap.plan(
        const PromptMaterializeContext(),
        document: const PromptDocument.empty(),
      ),
      isNull,
    );
    expect(
      await cap.provide(PromptProviderContext(cli: const AgentId('copilot'))),
      isEmpty,
    );
  });

  test('a named member contributes a role prompt', () async {
    const cap = CopilotPromptCapability();
    final contributions = await cap.provide(
      PromptProviderContext(
        cli: const AgentId('copilot'),
        // Name alone does not compose a role body; responsibilities do.
        member: const TeamMemberConfig(
          id: 'm1',
          name: 'Ada',
          responsibilities: 'Review the change.',
        ),
      ),
    );
    final list = contributions.toList();
    expect(list, hasLength(1));
    expect(list.single.id, 'copilot-member-role');
    expect(list.single.content.trim(), isNotEmpty);
  });
}
