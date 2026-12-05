import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'acp.dart';
import 'execution_host_services.dart';
import 'gemini_cli_tool.dart';

final _geminiLaunches = <ProtocolTransportPair>{
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.localPipe,
  ),
  ProtocolTransportPair(
    protocol: AgentProtocol.acp,
    transport: ExecutionTransport.sshExec,
  ),
};

final _geminiManifest = AgentManifest(
  engineId: 'gemini',
  flavorId: 'default',
  supportedAgentVersions: const {'*'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {
    ExecutionTransport.localPipe,
    ExecutionTransport.sshExec,
  },
  compatibleLaunches: _geminiLaunches,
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
    displayName: 'Gemini',
    icon: 'packages/teampilot_agent_gemini/assets/gemini.svg',
    usageCategory: 'cli',
    iconKey: 'gemini',
    fallbackIconKey: 'sparkle',
    usageColor: 0xFF4285F4,
  ),
);

@TeampilotAgentDescriptor(
  id: 'gemini',
  displayName: 'Gemini',
  icon: 'packages/teampilot_agent_gemini/assets/gemini.svg',
)
final class GeminiAgentDescriptor implements AgentDescriptor {
  const GeminiAgentDescriptor();

  @override
  AgentId get id => const AgentId('gemini');

  @override
  AgentManifest get manifest => _geminiManifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'gemini',
    preferencesPathKey: 'gemini',
    labelKey: 'gemini.displayName',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    final services = context.services.require<AgentCapabilitySource>();
    final host = context.services.supports(GeminiExecutionHostServices)
        ? context.services.require<GeminiExecutionHostServices>()
        : null;
    final tool = GeminiCliTool(
      acp: GeminiAcpCapability(credentialSource: host?.geminiCredentialSource),
    );
    final packageTypes = tool.capabilities
        .map((capability) => capability.runtimeType)
        .toSet();
    return _GeminiRuntimeDefinition(
      manifest: manifest,
      capabilities: List.unmodifiable([
        const StaticProtocolCapability(AgentProtocol.acp),
        StaticTransportCapability(_geminiLaunches),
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

final class _GeminiRuntimeDefinition implements AgentDefinition {
  const _GeminiRuntimeDefinition({
    required this.manifest,
    required List<AgentCapability> capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id = const AgentId('gemini');

  @override
  final AgentManifest manifest;

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> get capabilities => _capabilities;
}
