import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/headless.dart';
import 'opencode_cli_tool.dart';

final _opencodeLaunches = <ProtocolTransportPair>{
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.sshExec,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.tui,
    transport: ExecutionTransport.localPty,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.tui,
    transport: ExecutionTransport.sshPty,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.headless,
    transport: ExecutionTransport.localPipe,
  ),
};

final _opencodeManifest = AgentManifest(
  engineId: 'opencode',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {
    AgentProtocol.acp,
    AgentProtocol.tui,
    AgentProtocol.headless,
  },
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.localPty,
    ExecutionTransport.sshExec,
    ExecutionTransport.sshPty,
  },
  compatibleLaunches: _opencodeLaunches,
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
    displayName: 'OpenCode',
    icon: 'packages/teampilot_agent_opencode/assets/opencode.svg',
    usageCategory: 'cli',
    iconKey: 'opencode',
    fallbackIconKey: 'code',
    usageColor: 0xFF8B5CF6,
  ),
);

@TeampilotAgentDescriptor(
  id: 'opencode',
  displayName: 'OpenCode',
  icon: 'packages/teampilot_agent_opencode/assets/opencode.svg',
)
final class OpencodeAgentDescriptor implements AgentDescriptor {
  const OpencodeAgentDescriptor();

  @override
  AgentId get id => const AgentId('opencode');

  @override
  AgentManifest get manifest => _opencodeManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'opencode',
    preferencesPathKey: 'opencode',
    labelKey: 'opencode.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(AgentExecutionEnvironmentServices)
        ? context.services.require<AgentExecutionEnvironmentServices>()
        : null;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = OpencodeCliTool(
      environment: environment,
      acp: OpencodeAcpCapability(),
    );
    final headless = OpencodeHeadlessCapability(
      storage: host?.storage,
      providerCatalog: host?.providerCatalog,
      environment: environment,
    );
    final packageCapabilities = <AgentCapability>[
      ...tool.capabilities,
      headless,
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _OpencodeRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.tui),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_opencodeLaunches),
        ...packageCapabilities,
        ...services
            .capabilitiesFor(id)
            .where(
              (capability) => !packageTypes.contains(capability.runtimeType),
            ),
      ]),
    );
  }
}

final class _OpencodeRuntimeDefinition implements AgentDefinition {
  const _OpencodeRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('opencode');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
