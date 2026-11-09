import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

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
  Iterable<AgentCapability> get capabilities => const [
    _ClaudeMarkerCapability(),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Claude Code',
    icon: 'packages/teampilot_agent_claude/assets/claude.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty', 'acp'},
  );

  @override
  AgentUiFactory get ui => const _ClaudeUiFactory();
}

final class _ClaudeMarkerCapability implements AgentCapability {
  const _ClaudeMarkerCapability();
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
  }) async =>
      false;
}
