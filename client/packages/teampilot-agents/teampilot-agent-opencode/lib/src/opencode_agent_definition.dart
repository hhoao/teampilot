import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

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
  Iterable<AgentCapability> get capabilities => const [];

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
