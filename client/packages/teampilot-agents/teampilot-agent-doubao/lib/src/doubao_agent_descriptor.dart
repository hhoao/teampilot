import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show TerminalResourceHostServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'doubao_cli_tool.dart';
import 'provider/doubao_model_catalog.dart';

final _doubaoLaunches = <ProtocolTransportPair>{
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.sshExec,
  ),
};

final _doubaoManifest = AgentManifest(
  engineId: 'doubao',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  compatibleLaunches: _doubaoLaunches,
  requiredPorts: const {AgentCapabilitySource},
  ptyFallback: false,
  capabilities: const [
    CapabilitySpec(
      key: CapabilityKey<ProtocolCapability>(),
      cardinality: CapabilityCardinality.orderedMany,
      stage: CapabilityStage.start,
      roles: {
        ProductRole.simple,
        ProductRole.teamMember,
        ProductRole.headless,
        ProductRole.automation,
      },
    ),
    CapabilitySpec(
      key: CapabilityKey<TransportCapability>(),
      cardinality: CapabilityCardinality.exactlyOne,
      stage: CapabilityStage.start,
      roles: {
        ProductRole.simple,
        ProductRole.teamMember,
        ProductRole.headless,
        ProductRole.automation,
      },
    ),
  ],
  metadata: AgentMetadata(
    displayName: 'Doubao CLI',
    icon: 'packages/teampilot_agent_doubao/assets/doubao.svg',
    usageCategory: 'cli',
    iconKey: 'doubao',
    fallbackIconKey: 'sparkle',
    usageColor: 0xFF3D7EFF,
  ),
);

@TeampilotAgentDescriptor(
  id: 'doubao',
  displayName: 'Doubao CLI',
  icon: 'packages/teampilot_agent_doubao/assets/doubao.svg',
)
final class DoubaoAgentDescriptor implements AgentDescriptor {
  const DoubaoAgentDescriptor();

  @override
  AgentId get id => const AgentId('doubao');

  @override
  AgentManifest get manifest => _doubaoManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'doubao',
    preferencesPathKey: 'doubao',
    labelKey: 'doubao.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    if (context.services case final TerminalResourceHostServices host) {
      DoubaoModelCatalog.terminalResources = host.terminalResources;
    }
    final tool = const DoubaoCliTool(acp: DoubaoAcpCapability());
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _DoubaoRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        StaticTransportCapability(_doubaoLaunches),
        ...tool.capabilities,
        ...services
            .capabilitiesFor(id)
            .where(
              (capability) => !packageTypes.contains(capability.runtimeType),
            ),
      ]),
    );
  }
}

final class _DoubaoRuntimeDefinition implements AgentDefinition {
  const _DoubaoRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('doubao');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
