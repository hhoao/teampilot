import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'native_commands.dart';
import 'roster_activity_capability.dart';
import 'terminal_behavior.dart';
import 'chat_interaction.dart';
import 'session_usage.dart';
import 'hook_support.dart';
import 'ai_history_capability.dart';
import 'acp.dart';
import 'team_behavior.dart';
import 'prompt.dart';

@TeampilotAgent(
  id: 'claude',
  displayName: 'Claude Code',
  icon: 'packages/teampilot_agent_claude/assets/claude.svg',
)
final class ClaudeAgentDefinition implements AgentDefinition {
  ClaudeAgentDefinition(this.context);

  final AgentContext context;

  @override
  AgentId get id => const AgentId('claude');

  @override
  Iterable<AgentCapability> get capabilities => [
    ClaudePromptCapability(),
    ClaudeTeamBehavior(),
    ClaudeAcpCapability(),
    ClaudeAiHistoryCapability(),
    ClaudeSessionUsageCapability(),
    ClaudeChatInteraction(),
    const ClaudeNativeCommands(),
    const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
    ClaudeRosterActivityCapability(fs: context.ports.fileSystem!),
    const ClaudeTerminalBehavior(),
    claudeHookSupport,
    const CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Claude Code',
    icon: 'packages/teampilot_agent_claude/assets/claude.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty', 'acp'},
    iconKey: 'claude',
    usageColor: 0xFFD97757,
  );

  @override
  AgentUiFactory get ui => const _ClaudeUiFactory();
}

final class _ClaudeUiFactory implements AgentUiFactory {
  const _ClaudeUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
