import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/teampilot_common.dart';

/// Wraps a package tool definition for launch-assembler unit tests without
/// constructing the app-wide registry.
kernel.AgentDefinition kernelDefinitionOf(CliToolDefinition tool) =>
    _CliToolKernelAdapter(tool);

final class _CliToolKernelAdapter implements kernel.AgentDefinition {
  _CliToolKernelAdapter(this._tool);

  final CliToolDefinition _tool;

  @override
  AgentId get id => _tool.id;

  @override
  kernel.AgentManifest get manifest => kernel.AgentManifest(
    engineId: _tool.id.value,
    flavorId: 'test',
    supportedAgentVersions: const {'*'},
    supportedProtocols: const {kernel.AgentProtocol.acp},
    supportedTransports: const {kernel.ExecutionTransport.localPipe},
    compatibleLaunches: {
      kernel.ProtocolTransportPair(
        protocol: kernel.AgentProtocol.acp,
        transport: kernel.ExecutionTransport.localPipe,
      ),
    },
    requiredPorts: const {},
    capabilities: const [],
    metadata: kernel.AgentMetadata(
      displayName: _tool.id.value,
      icon: '',
      usageCategory: 'cli',
    ),
  );

  @override
  List<kernel.AgentCapability> get capabilities =>
      _tool.capabilities.cast<kernel.AgentCapability>().toList(growable: false);
}
