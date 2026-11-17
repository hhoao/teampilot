import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'hook_support.dart';

@TeampilotAgent(
  id: 'qoder-cn',
  displayName: 'Qoder CN',
  icon: 'packages/teampilot_agent_qoder_cn/assets/qoder_cn.svg',
)
final class QodercnAgentDefinition implements AgentDefinition {
  QodercnAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('qoder-cn');

  @override
  Iterable<AgentCapability> get capabilities => const [
    qoderCnHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Qoder CN',
    icon: 'packages/teampilot_agent_qoder_cn/assets/qoder_cn.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'qoder',
    usageColor: 0xFF6B4EFF,
  );

  @override
  AgentUiFactory get ui => const _QodercnUiFactory();
}

final class _QodercnUiFactory implements AgentUiFactory {
  const _QodercnUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
