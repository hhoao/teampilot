import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'mcp.dart';
import 'session_usage.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'ai_history_capability.dart';
import 'acp.dart';
import 'prompt.dart';

@TeampilotAgent(
  id: 'qoder',
  displayName: 'Qoder',
  icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
)
final class QoderAgentDefinition implements AgentDefinition {
  QoderAgentDefinition(this.context);

  // 10.3 capabilities will consume context.ports.
  final AgentContext context;

  @override
  AgentId get id => const AgentId('qoder');

  @override
  Iterable<AgentCapability> get capabilities => const [
    QoderPromptCapability(),
    QoderAcpCapability(),
    QoderAiHistoryCapability(),
    QoderHookWriter(hookSupport: qoderHookSupport),
    QoderSessionUsageCapability(),
    QoderMcpCapability(),
    qoderHookSupport,
    CacheLayoutCapability([]),
  ];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Qoder',
    icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'qoder',
    usageColor: 0xFF6B4EFF,
  );

  @override
  AgentUiFactory get ui => const _QoderUiFactory();
}

final class _QoderUiFactory implements AgentUiFactory {
  const _QoderUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
