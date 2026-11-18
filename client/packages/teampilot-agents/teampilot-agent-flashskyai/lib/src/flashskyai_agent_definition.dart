import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'terminal_behavior.dart';
import 'native_commands.dart';
import 'chat_interaction.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'ai_history_capability.dart';
import 'team_behavior.dart';
import 'prompt.dart';

@TeampilotAgent(
  id: 'flashskyai',
  displayName: 'FlashSky',
  icon: 'packages/teampilot_agent_flashskyai/assets/flashskyai.svg',
)
final class FlashskyaiAgentDefinition implements AgentDefinition {
  FlashskyaiAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('flashskyai');

  @override
  Iterable<AgentCapability> get capabilities => const [
    FlashskyaiPromptCapability(),
    FlashskyaiTeamBehavior(),
    FlashskyaiAiHistoryCapability(),
    FlashskyaiHookWriter(),
    FlashskyaiChatInteraction(),
    FlashskyaiNativeCommands(),
    FlashskyaiTerminalBehavior(),
    flashskyaiHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'FlashSky',
    icon: 'packages/teampilot_agent_flashskyai/assets/flashskyai.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'claude',
    usageColor: 0xFFF59E0B,
  );

  @override
  AgentUiFactory get ui => const _FlashskyaiUiFactory();
}

final class _FlashskyaiUiFactory implements AgentUiFactory {
  const _FlashskyaiUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
