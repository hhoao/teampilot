import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_common/agent_id.dart';

/// Minimal kernel definition for `AgentCatalog` test seams.
class TestKernelAgentDefinition implements AgentDefinition {
  const TestKernelAgentDefinition({required this.id, required this.metadata});

  @override
  final AgentId id;

  final AgentMetadata metadata;

  @override
  List<AgentCapability> get capabilities => const [];

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: id.value,
    flavorId: 'default',
    supportedAgentVersions: const {'*'},
    supportedProtocols: const {},
    supportedTransports: const {},
    compatibleLaunches: const {},
    requiredPorts: const {},
    capabilities: const [],
    metadata: metadata,
  );
}
