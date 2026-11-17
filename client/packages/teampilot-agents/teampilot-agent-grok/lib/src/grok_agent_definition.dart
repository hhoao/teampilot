import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'session_usage.dart';
import 'acp.dart';

@TeampilotAgent(
  id: 'grok',
  displayName: 'Grok',
  icon: 'packages/teampilot_agent_grok/assets/grok.svg',
)
final class GrokAgentDefinition implements AgentDefinition {
  GrokAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('grok');

  @override
  Iterable<AgentCapability> get capabilities => const [
    GrokAcpCapability(),
    GrokSessionUsageCapability(),
    GrokNativeCommands(),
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
    displayName: 'Grok',
    icon: 'packages/teampilot_agent_grok/assets/grok.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'grok',
    usageColor: 0xFF111111,
  );

  @override
  AgentUiFactory get ui => const _GrokUiFactory();
}

final class _GrokUiFactory implements AgentUiFactory {
  const _GrokUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
