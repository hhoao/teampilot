import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'terminal_behavior.dart';
import 'native_commands.dart';
import 'team_behavior.dart';
import 'chat_interaction.dart';
import 'session_usage.dart';
import 'acp.dart';

@TeampilotAgent(
  id: 'codex',
  displayName: 'Codex',
  icon: 'packages/teampilot_agent_codex/assets/codex.svg',
)
final class CodexAgentDefinition implements AgentDefinition {
  CodexAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('codex');

  @override
  Iterable<AgentCapability> get capabilities => const [
    CodexAcpCapability(),
    CodexSessionUsageCapability(),
    CodexChatInteraction(),
    CodexTeamBehavior(),
    CodexNativeCommands(),
    CodexTerminalBehavior(),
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
      HookEvent.shellCommandRequest: HookCliSupport(
        supported: true,
        nativeEvent: 'ShellCommandRequest',
      ),
    }),
    CacheLayoutCapability([
      CliCacheBinding(cacheRel: 'tmp-plugins', toolRel: '.tmp/plugins'),
      CliCacheBinding(cacheRel: 'plugins-cache', toolRel: 'plugins/cache'),
      CliCacheBinding(
        cacheRel: 'remote-plugin-catalog',
        toolRel: 'cache/remote_plugin_catalog',
      ),
    ]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Codex',
    icon: 'packages/teampilot_agent_codex/assets/codex.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'openai',
    usageColor: 0xFF10A37F,
  );

  @override
  AgentUiFactory get ui => const _CodexUiFactory();
}

final class _CodexUiFactory implements AgentUiFactory {
  const _CodexUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
