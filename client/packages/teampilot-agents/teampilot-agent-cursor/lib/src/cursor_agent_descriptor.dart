import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentExecutionEnvironmentServices;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'capabilities/headless.dart';
import 'capabilities/terminal_behavior.dart';
import 'cursor_cli_tool.dart';

final _cursorLaunches = <ProtocolTransportPair>{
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

final _cursorManifest = AgentManifest(
  engineId: 'cursor',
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
  compatibleLaunches: _cursorLaunches,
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
    displayName: 'Cursor',
    icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
    usageCategory: 'cli',
    iconKey: 'cursor',
    fallbackIconKey: 'pointer',
    usageColor: 0xFF2F80ED,
  ),
);

@TeampilotAgentDescriptor(
  id: 'cursor',
  displayName: 'Cursor',
  icon: 'packages/teampilot_agent_cursor/assets/cursor.svg',
)
final class CursorAgentDescriptor implements AgentDescriptor {
  const CursorAgentDescriptor();

  @override
  AgentId get id => const AgentId('cursor');

  @override
  AgentManifest get manifest => _cursorManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'cursor-agent',
    preferencesPathKey: 'cursor',
    labelKey: 'cursor.displayName',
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
    final tool = CursorCliTool(environment: environment);
    final terminalBehavior = CursorTerminalBehavior();
    final headless = CursorHeadlessCapability(
      storage: host?.storage,
      providerCatalog: host?.providerCatalog,
      environment: environment,
    );
    final packageCapabilities = <AgentCapability>[
      ...tool.capabilities,
      terminalBehavior,
      headless,
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _CursorRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.tui),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_cursorLaunches),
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

final class _CursorRuntimeDefinition implements AgentDefinition {
  const _CursorRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('cursor');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
