import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'native_commands.dart';
import 'roster_activity_capability.dart';
import 'terminal_behavior.dart';
import 'chat_interaction.dart';
import 'session_usage.dart';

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
    ClaudeSessionUsageCapability(),
    ClaudeChatInteraction(),
    const ClaudeNativeCommands(),
    const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
    ClaudeRosterActivityCapability(fs: context.ports.fileSystem!),
    const ClaudeTerminalBehavior(),
    const HookSupportCapability({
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
