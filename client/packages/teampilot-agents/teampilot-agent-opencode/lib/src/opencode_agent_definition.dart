import 'capabilities/hook_events.dart';
import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'terminal_behavior.dart';
import 'native_commands.dart';
import 'team_behavior.dart';
import 'chat_interaction.dart';
import 'acp.dart';
import 'prompt.dart';
import 'ai_history_capability.dart';
import 'session_usage.dart';

@TeampilotAgent(
  id: 'opencode',
  displayName: 'OpenCode',
  icon: 'packages/teampilot_agent_opencode/assets/opencode.svg',
)
final class OpencodeAgentDefinition implements AgentDefinition {
  OpencodeAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('opencode');

  @override
  Iterable<AgentCapability> get capabilities => const [
    OpencodeSessionUsageCapability(),
    OpencodeAiHistoryCapability(),
    OpencodePromptCapability(),
    OpencodeAcpCapability(),
    OpencodeChatInteraction(),
    OpencodeTeamBehavior(),
    OpencodeNativeCommands(),
    OpencodeTerminalBehavior(),
    HookSupportCapability({
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'chat.message',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'tool.execute.before',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'tool.execute.after',
      ),
      HookEvent.permissionRequest: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'permission.asked',
      ),
      HookEvent.stop: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'session.idle',
      ),
    }),
    CacheLayoutCapability([
      CliCacheBinding(
        cacheRel: 'package.json',
        toolRel: 'package.json',
        isFile: true,
      ),
      CliCacheBinding(
        cacheRel: 'package-lock.json',
        toolRel: 'package-lock.json',
        isFile: true,
      ),
      CliCacheBinding(cacheRel: 'node_modules', toolRel: 'node_modules'),
    ]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'OpenCode',
    icon: 'packages/teampilot_agent_opencode/assets/opencode.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'opencode',
    usageColor: 0xFF8B5CF6,
  );

  @override
  AgentUiFactory get ui => const _OpencodeUiFactory();
}

final class _OpencodeUiFactory implements AgentUiFactory {
  const _OpencodeUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
