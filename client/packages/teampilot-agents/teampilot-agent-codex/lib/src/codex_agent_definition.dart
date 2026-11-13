import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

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
  Iterable<AgentCapability> get capabilities => const [];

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
