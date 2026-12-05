import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'capabilities/headless.dart';
import 'qoder_cli_tool.dart';
import 'qoder_flavor.dart';

final _qoderLaunches = <ProtocolTransportPair>{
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

final _qoderManifest = AgentManifest(
  engineId: 'qoder',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  compatibleLaunches: _qoderLaunches,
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
    displayName: 'Qoder',
    icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
    usageCategory: 'cli',
    iconKey: 'qoder',
    fallbackIconKey: 'terminalFilled',
    usageColor: 0xFF6B4EFF,
  ),
);

@TeampilotAgentDescriptor(
  id: 'qoder',
  displayName: 'Qoder',
  icon: 'packages/teampilot_agent_qoder/assets/qoder.svg',
)
final class QoderAgentDescriptor implements AgentDescriptor {
  const QoderAgentDescriptor();

  @override
  AgentId get id => const AgentId('qoder');

  @override
  AgentManifest get manifest => _qoderManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'qodercli',
    preferencesPathKey: 'qoder',
    labelKey: 'qoder.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(AgentExecutionEnvironmentServices)
        ? context.services.require<AgentExecutionEnvironmentServices>()
        : null;
    const flavor = QoderFlavor.global;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = QoderCliTool(flavor: flavor);
    final packageCapabilities = <AgentCapability>[
      ...tool.capabilities,
      QoderHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        flavor: flavor,
        environment: environment,
      ),
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _QoderRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_qoderLaunches),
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

final class _QoderRuntimeDefinition implements AgentDefinition {
  const _QoderRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('qoder');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
