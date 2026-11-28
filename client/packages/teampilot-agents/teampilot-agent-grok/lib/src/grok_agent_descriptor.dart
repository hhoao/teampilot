import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/headless.dart';
import 'execution_host_services.dart';
import 'grok_cli_tool.dart';

final _grokLaunches = <ProtocolTransportPair>{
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

final _grokManifest = AgentManifest(
  engineId: 'grok',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  ptyFallback: false,
  compatibleLaunches: _grokLaunches,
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
    displayName: 'Grok',
    icon: 'packages/teampilot_agent_grok/assets/grok.svg',
    usageCategory: 'cli',
    iconKey: 'grok',
    fallbackIconKey: 'sparkleMotion',
    usageColor: 0xFF111111,
  ),
);

@TeampilotAgentDescriptor(
  id: 'grok',
  displayName: 'Grok',
  icon: 'packages/teampilot_agent_grok/assets/grok.svg',
)
final class GrokAgentDescriptor implements AgentDescriptor {
  const GrokAgentDescriptor();

  @override
  AgentId get id => const AgentId('grok');

  @override
  AgentManifest get manifest => _grokManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'grok',
    preferencesPathKey: 'grok',
    labelKey: 'grok.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(GrokExecutionHostServices)
        ? context.services.require<GrokExecutionHostServices>()
        : null;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = GrokCliTool(
      acp: GrokAcpCapability(credentialSource: host?.grokCredentialSource),
      headless: GrokHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        authority: host?.grokOAuthAuthority,
        environment: environment,
      ),
    );
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _GrokRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_grokLaunches),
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

final class _GrokRuntimeDefinition implements AgentDefinition {
  const _GrokRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('grok');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
