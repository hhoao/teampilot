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
    // `logs`/`tmp` are debug/scratch output; `file-history` holds per-edit
    // backups.
    const DeclaredSessionCleanupCapability(
      disposableLogPaths: ['logs', 'file-history', 'tmp'],
    ),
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
}
