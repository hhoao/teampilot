import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/headless.dart';
import 'codebuddy_cli_tool.dart';

final _codebuddyLaunches = <ProtocolTransportPair>{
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

final _codebuddyManifest = AgentManifest(
  engineId: 'codebuddy',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  compatibleLaunches: _codebuddyLaunches,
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
    displayName: 'CodeBuddy',
    icon: 'packages/teampilot_agent_codebuddy/assets/codebuddy.svg',
    usageCategory: 'cli',
    iconKey: 'codebuddy',
    fallbackIconKey: 'workspace',
    usageColor: 0xFF1E6FFF,
  ),
);

@TeampilotAgentDescriptor(
  id: 'codebuddy',
  displayName: 'CodeBuddy',
  icon: 'packages/teampilot_agent_codebuddy/assets/codebuddy.svg',
)
final class CodebuddyAgentDescriptor implements AgentDescriptor {
  const CodebuddyAgentDescriptor();

  @override
  AgentId get id => const AgentId('codebuddy');

  @override
  AgentManifest get manifest => _codebuddyManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'codebuddy',
    preferencesPathKey: 'codebuddy',
    labelKey: 'codebuddy.displayName',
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
    final tool = CodebuddyCliTool(acp: CodebuddyAcpCapability());
    final headless = CodebuddyHeadlessCapability(
      storage: host?.storage,
      providerCatalog: host?.providerCatalog,
    );
    final packageCapabilities = <AgentCapability>[
      ...tool.capabilities,
      headless,
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _CodebuddyRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_codebuddyLaunches),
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

final class _CodebuddyRuntimeDefinition implements AgentDefinition {
  const _CodebuddyRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('codebuddy');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
