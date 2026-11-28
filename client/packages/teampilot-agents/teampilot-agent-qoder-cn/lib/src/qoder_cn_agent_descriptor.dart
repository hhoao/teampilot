import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpCapability,
        AgentExecutionEnvironmentServices,
        CacheLayoutCapability,
        ClaudeFamilyHooksJsonDialect,
        HookImportCapability,
        StaticHookImportCapability,
        TeamBehaviorCapability;
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show AgentHostEnvironment, AgentHostEnvironmentServices;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart'
    show QoderCliTool, QoderFlavor;

import 'acp.dart';
import 'execution_host_services.dart';
import 'headless.dart';
import 'hook_support.dart';
import 'team_behavior.dart';

final _qoderCnLaunches = <ProtocolTransportPair>{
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

final _qoderCnManifest = AgentManifest(
  engineId: 'qoder',
  flavorId: 'cn',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp, AgentProtocol.headless},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  compatibleLaunches: _qoderCnLaunches,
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
    displayName: 'Qoder CN',
    icon: 'packages/teampilot_agent_qoder_cn/assets/qoder_cn.svg',
    usageCategory: 'cli',
    iconKey: 'qoder',
    fallbackIconKey: 'terminalFilled',
    usageColor: 0xFF6B4EFF,
  ),
);

@TeampilotAgentDescriptor(
  id: 'qoder-cn',
  displayName: 'Qoder CN',
  icon: 'packages/teampilot_agent_qoder_cn/assets/qoder_cn.svg',
)
final class QoderCnAgentDescriptor implements AgentDescriptor {
  const QoderCnAgentDescriptor();

  @override
  AgentId get id => const AgentId('qoder-cn');

  @override
  AgentManifest get manifest => _qoderCnManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'qoderclicn',
    preferencesPathKey: 'qoder-cn',
    labelKey: 'qoder.displayNameCn',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(AgentExecutionEnvironmentServices)
        ? context.services.require<AgentExecutionEnvironmentServices>()
        : null;
    final hostExecution =
        context.services.supports(QoderCnExecutionHostServices)
        ? context.services.require<QoderCnExecutionHostServices>()
        : null;
    // The global Qoder tool already carries the full capability set for both
    // flavors; reuse its CN flavor and replace only the CN-specific ACP/team/
    // hook pieces so qoder-cn keeps its seed-session headless wiring.
    final environment = context.services.supports(AgentHostEnvironmentServices)
        ? context.services
              .require<AgentHostEnvironmentServices>()
              .hostEnvironment
        : const AgentHostEnvironment.standard();
    final tool = QoderCliTool(flavor: QoderFlavor.cn);
    final packageCapabilities = <AgentCapability>[
      for (final capability in tool.capabilities)
        if (capability is! AcpCapability &&
            capability is! TeamBehaviorCapability &&
            capability is! HookImportCapability)
          capability,
      const QoderCnAcpCapability(),
      const QoderCnTeamBehavior(),
      qoderCnHookSupport,
      const StaticHookImportCapability(
        dialect: ClaudeFamilyHooksJsonDialect(),
        hookSupport: qoderCnHookSupport,
      ),
      QoderCnHeadlessCapability(
        storage: host?.storage,
        providerCatalog: host?.providerCatalog,
        seedSessionAuth: hostExecution?.qoderCnSeedSessionAuth,
        environment: environment,
      ),
      const CacheLayoutCapability([]),
    ];
    final packageTypes = packageCapabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _QoderCnRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        const StaticProtocolCapability(AgentProtocol.headless),
        StaticTransportCapability(_qoderCnLaunches),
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

final class _QoderCnRuntimeDefinition implements AgentDefinition {
  const _QoderCnRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('qoder-cn');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
