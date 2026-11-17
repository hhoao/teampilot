import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'native_commands.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'acp.dart';

@TeampilotAgent(
  id: 'antigravity',
  displayName: 'Antigravity',
  icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
)
final class AntigravityAgentDefinition implements AgentDefinition {
  AntigravityAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('antigravity');

  @override
  Iterable<AgentCapability> get capabilities => const [
    AntigravityAcpCapability(),
    AntigravitySessionUsageCapability(),
    AntigravityMcpCapability(),
    AntigravityNativeCommands(),
    HookSupportCapability({
      HookEvent.sessionStart: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionStart',
      ),
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'PreInvocation',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PreToolUse',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUse',
      ),
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    }),
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Antigravity',
    icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'gemini',
    usageColor: 0xFF34A853,
  );

  @override
  AgentUiFactory get ui => const _AntigravityUiFactory();
}

final class _AntigravityUiFactory implements AgentUiFactory {
  const _AntigravityUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
