import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AgentHostEnvironment,
        AgentHostEnvironmentServices,
        DefaultAcpSettingsCapability;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/acp_adapter_installer.dart';
import 'capabilities/headless.dart';
import 'codex_cli_tool.dart';
import 'execution_host_services.dart';

final _codexLaunches = <ProtocolTransportPair>{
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

final _codexManifest = AgentManifest(
  engineId: 'codex',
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
  compatibleLaunches: _codexLaunches,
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
    displayName: 'Codex',
    icon: 'packages/teampilot_agent_codex/assets/codex.svg',
    usageCategory: 'cli',
    iconKey: 'openai',
    fallbackIconKey: 'integrationInstructions',
    usageColor: 0xFF10A37F,
  ),
);

@TeampilotAgentDescriptor(
  id: 'codex',
  displayName: 'Codex',
  icon: 'packages/teampilot_agent_codex/assets/codex.svg',
)
final class CodexAgentDescriptor implements AgentDescriptor {
  const CodexAgentDescriptor();

  @override
  AgentId get id => const AgentId('codex');

  @override
  AgentManifest get manifest => _codexManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'codex',
    preferencesPathKey: 'codex',
    labelKey: 'codex.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(CodexExecutionHostServices)
        ? context.services.require<CodexExecutionHostServices>()
        : null;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = CodexCliTool(
      environment: environment,
      acp: CodexAcpCapability(
        authSource: host?.codexAcpAuthSource,
        locateAdapter: host?.codexLocateAdapter,
        codexPathSource: host?.codexPathSource,
      ),
      acpSettings: DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: CodexAcpCapability.adapterName,
        adapterInstaller: CodexAcpAdapterInstaller(
          releases: host?.acpAdapterReleases,
        ),
      ),
      headless: CodexHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        environment: environment,
      ),
    );
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _CodexRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.tui),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_codexLaunches),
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

final class _CodexRuntimeDefinition implements AgentDefinition {
  const _CodexRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('codex');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
