import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'chat_interaction.dart';

@TeampilotAgent(
  id: 'cursor',
  displayName: 'Cursor',
  icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
)
final class CursorAgentDefinition implements AgentDefinition {
  CursorAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('cursor');

  @override
  Iterable<AgentCapability> get capabilities => const [
    CursorChatInteraction(),
    CursorMcpCapability(),
    CursorNativeCommands(),
    HookSupportCapability({
      HookEvent.sessionStart: HookCliSupport(
        supported: true,
        nativeEvent: 'sessionStart',
      ),
      HookEvent.sessionEnd: HookCliSupport(
        supported: true,
        nativeEvent: 'sessionEnd',
      ),
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        nativeEvent: 'beforeSubmitPrompt',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'preToolUse',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'postToolUse',
      ),
      HookEvent.postToolUseFailure: HookCliSupport(
        supported: true,
        nativeEvent: 'postToolUseFailure',
      ),
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'stop'),
      HookEvent.subagentStart: HookCliSupport(
        supported: true,
        nativeEvent: 'subagentStart',
      ),
      HookEvent.subagentStop: HookCliSupport(
        supported: true,
        nativeEvent: 'subagentStop',
      ),
      HookEvent.preCompact: HookCliSupport(
        supported: true,
        nativeEvent: 'preCompact',
      ),
      HookEvent.shellCommandRequest: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'beforeShellExecution',
      ),
    }),
    CacheLayoutCapability([
      CliCacheBinding(
        cacheRel: 'plugins/cache',
        toolRel: 'home/.cursor/plugins/cache',
      ),
      CliCacheBinding(
        cacheRel: 'statsig-cache.json',
        toolRel: 'home/.cursor/statsig-cache.json',
        isFile: true,
      ),
    ]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Cursor',
    icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'cursor',
    usageColor: 0xFF2F80ED,
  );

  @override
  AgentUiFactory get ui => const _CursorUiFactory();
}

final class _CursorUiFactory implements AgentUiFactory {
  const _CursorUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
