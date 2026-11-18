import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'acp.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'ai_history_capability.dart';
import 'prompt.dart';

@TeampilotAgent(
  id: 'codebuddy',
  displayName: 'CodeBuddy',
  icon: 'packages/teampilot_agent_codebuddy/assets/codebuddy.svg',
)
final class CodebuddyAgentDefinition implements AgentDefinition {
  CodebuddyAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('codebuddy');

  @override
  Iterable<AgentCapability> get capabilities => const [
    CodebuddyPromptCapability(),
    CodebuddyAiHistoryCapability(),
    CodebuddyHookWriter(),
    CodebuddyAcpCapability(),
    CodebuddySessionUsageCapability(),
    CodebuddyMcpCapability(),
    codebuddyHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'CodeBuddy',
    icon: 'packages/teampilot_agent_codebuddy/assets/codebuddy.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'codebuddy',
    usageColor: 0xFF1E6FFF,
  );

  @override
  AgentUiFactory get ui => const _CodebuddyUiFactory();
}

final class _CodebuddyUiFactory implements AgentUiFactory {
  const _CodebuddyUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
