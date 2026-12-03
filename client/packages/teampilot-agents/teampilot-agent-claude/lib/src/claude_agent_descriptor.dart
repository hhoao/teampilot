import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AgentHostEnvironment,
        AgentHostEnvironmentServices,
        DefaultAcpSettingsCapability;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/acp_adapter_installer.dart';
import 'capabilities/headless.dart';
import 'claude_cli_tool.dart';
import 'execution_host_services.dart';

final _claudeLaunches = <ProtocolTransportPair>{
  const ProtocolTransportPair(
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

final _claudeManifest = AgentManifest(
  engineId: 'claude',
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
  compatibleLaunches: _claudeLaunches,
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
    displayName: 'Claude Code',
    icon: 'packages/teampilot_agent_claude/assets/claude.svg',
    usageCategory: 'cli',
    iconKey: 'claude',
    fallbackIconKey: 'terminal',
    usageColor: 0xFFD97757,
  ),
);

@TeampilotAgentDescriptor(
  id: 'claude',
  displayName: 'Claude Code',
  icon: 'packages/teampilot_agent_claude/assets/claude.svg',
)
final class ClaudeAgentDescriptor implements AgentDescriptor {
  const ClaudeAgentDescriptor();

  @override
  AgentId get id => const AgentId('claude');

  @override
  AgentManifest get manifest => _claudeManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'claude',
    preferencesPathKey: 'claude',
    labelKey: 'claude.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(ClaudeExecutionHostServices)
        ? context.services.require<ClaudeExecutionHostServices>()
        : null;
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = ClaudeCliTool(
      environment: environment,
      acp: ClaudeAcpCapability(
        authSource: host?.claudeAcpAuthSource,
        locateAdapter: host?.claudeLocateAdapter,
      ),
      acpSettings: DefaultAcpSettingsCapability(
        usesSeparateAdapter: true,
        adapterExecutableName: ClaudeAcpCapability.adapterName,
        adapterInstaller: ClaudeAcpAdapterInstaller(
          releases: host?.acpAdapterReleases,
        ),
      ),
      headless: ClaudeHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        environment: environment,
      ),
    );
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _ClaudeRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.tui),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_claudeLaunches),
        ...services
            .capabilitiesFor(id)
            .where(
              (capability) => !packageTypes.contains(capability.runtimeType),
            ),
        ...tool.capabilities,
      ]),
    );
  }
}

final class _ClaudeRuntimeDefinition implements AgentDefinition {
  const _ClaudeRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('claude');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
