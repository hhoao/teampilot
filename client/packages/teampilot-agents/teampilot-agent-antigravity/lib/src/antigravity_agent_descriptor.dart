import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'antigravity_cli_tool.dart';
import 'execution_host_services.dart';
import 'headless.dart';

final _antigravityLaunches = <ProtocolTransportPair>{
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.sshExec,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.headless,
    transport: ExecutionTransport.localPipe,
  ),
};

final _antigravityManifest = AgentManifest(
  engineId: 'antigravity',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  ptyFallback: false,
  compatibleLaunches: _antigravityLaunches,
  requiredPorts: const {AgentCapabilitySource},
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
    displayName: 'Antigravity',
    icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
    usageCategory: 'cli',
    iconKey: 'gemini',
    fallbackIconKey: 'rocket',
    usageColor: 0xFF34A853,
  ),
);

@TeampilotAgentDescriptor(
  id: 'antigravity',
  displayName: 'Antigravity',
  icon: 'packages/teampilot_agent_antigravity/assets/antigravity.svg',
)
final class AntigravityAgentDescriptor implements AgentDescriptor {
  const AntigravityAgentDescriptor();

  @override
  AgentId get id => const AgentId('antigravity');

  @override
  AgentManifest get manifest => _antigravityManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'agy',
    preferencesPathKey: 'cli.antigravity.path',
    labelKey: 'antigravity.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(AntigravityExecutionHostServices)
        ? context.services.require<AntigravityExecutionHostServices>()
        : null;
    final tool = AntigravityCliTool(
      acp: AntigravityAcpCapability(
        model: host?.antigravityModel,
        adapterPath: host?.antigravityAdapterPath,
      ),
      headless: const AntigravityHeadlessCapability(),
    );
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _AntigravityRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_antigravityLaunches),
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

final class _AntigravityRuntimeDefinition implements AgentDefinition {
  const _AntigravityRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('antigravity');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
