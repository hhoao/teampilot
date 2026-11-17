import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'terminal_behavior.dart';
import 'native_commands.dart';
import 'chat_interaction.dart';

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
    FlashskyaiChatInteraction(),
    FlashskyaiNativeCommands(),
    FlashskyaiTerminalBehavior(),
    HookSupportCapability({
      HookEvent.sessionStart: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionStart',
      ),
      HookEvent.sessionEnd: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionEnd',
      ),
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        nativeEvent: 'UserPromptSubmit',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PreToolUse',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUse',
      ),
      HookEvent.postToolUseFailure: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUseFailure',
      ),
      HookEvent.permissionRequest: HookCliSupport(
        supported: true,
        nativeEvent: 'PermissionRequest',
      ),
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'Stop'),
      HookEvent.stopFailure: HookCliSupport(
        supported: true,
        nativeEvent: 'StopFailure',
      ),
      HookEvent.subagentStart: HookCliSupport(
        supported: true,
        nativeEvent: 'SubagentStart',
      ),
      HookEvent.subagentStop: HookCliSupport(
        supported: true,
        nativeEvent: 'SubagentStop',
      ),
      HookEvent.preCompact: HookCliSupport(
        supported: true,
        nativeEvent: 'PreCompact',
      ),
      HookEvent.notification: HookCliSupport(
        supported: true,
        nativeEvent: 'Notification',
      ),
    }),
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
