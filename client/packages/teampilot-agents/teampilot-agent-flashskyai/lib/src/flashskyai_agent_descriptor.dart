import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'capabilities/headless.dart';
import 'flashskyai_cli_tool.dart';

final _flashskyaiLaunches = <ProtocolTransportPair>{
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

final _flashskyaiManifest = AgentManifest(
  engineId: 'flashskyai',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.tui, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.localPty,
    ExecutionTransport.sshPty,
  },
  compatibleLaunches: _flashskyaiLaunches,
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
    displayName: 'FlashSky',
    icon: 'packages/teampilot_agent_flashskyai/assets/flashskyai.svg',
    usageCategory: 'cli',
    iconKey: 'claude',
    fallbackIconKey: 'bolt',
    usageColor: 0xFFF59E0B,
  ),
);

@TeampilotAgentDescriptor(
  id: 'flashskyai',
  displayName: 'FlashSky',
  icon: 'packages/teampilot_agent_flashskyai/assets/flashskyai.svg',
)
final class FlashskyaiAgentDescriptor implements AgentDescriptor {
  const FlashskyaiAgentDescriptor();

  @override
  AgentId get id => const AgentId('flashskyai');

  @override
  AgentManifest get manifest => _flashskyaiManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'flashskyai',
    preferencesPathKey: 'flashskyai',
    labelKey: 'flashskyai.displayName',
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
    final tool = FlashskyaiCliTool(environment: environment);
    final headless = FlashskyaiHeadlessCapability(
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
    return _FlashskyaiRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.tui),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_flashskyaiLaunches),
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

final class _FlashskyaiRuntimeDefinition implements AgentDefinition {
  const _FlashskyaiRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('flashskyai');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
