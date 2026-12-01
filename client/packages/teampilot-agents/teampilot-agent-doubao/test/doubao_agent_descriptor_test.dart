import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show FullscreenInputReadiness, McpCapability;
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('descriptor is ACP-only and keeps a resolvable fallback icon', () {
    const descriptor = DoubaoAgentDescriptor();
    final manifest = descriptor.manifest;
    expect(descriptor.id, const AgentId('doubao'));
    expect(manifest.ptyFallback, isFalse);
    expect(manifest.supportedProtocols, {AgentProtocol.acp});
    expect(manifest.supportedTransports, {
      ExecutionTransport.localPipe,
      ExecutionTransport.sshExec,
    });
    expect(manifest.metadata.displayName, 'Doubao CLI');
    expect(manifest.metadata.iconKey, 'doubao');
    expect(manifest.metadata.fallbackIconKey, 'sparkle');
    expect(manifest.metadata.usageColor, 0xFF3D7EFF);
    final policy = descriptor.createExecutablePolicy();
    expect(policy.defaultExecutableName, 'doubao');
    expect(policy.preferencesPathKey, 'doubao');
    expect(policy.labelKey, 'doubao.displayName');
  });

  test('runtime catalog keeps cli capabilities and drops duplicate host types', () {
    const descriptor = DoubaoAgentDescriptor();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(
        _FakeCapabilitySource([
          const DoubaoAcpCapability(),
          _FakeCapability(),
        ]),
      ),
      defaultId: descriptor.id,
    );
    final types = registry
        .require(descriptor.id)
        .capabilities
        .map((capability) => capability.runtimeType)
        .toList();
    expect(types, [
      StaticProtocolCapability,
      StaticTransportCapability,
      ...const DoubaoCliTool().capabilities.map(
        (capability) => capability.runtimeType,
      ),
      _FakeCapability,
    ]);
    expect(types.where((type) => type == DoubaoAcpCapability), hasLength(1));
    expect(
      registry.require(descriptor.id).capabilities.whereType<DoubaoAcpSettings>(),
      hasLength(1),
    );
  });

  test('a missing capability source is a configuration error', () {
    const descriptor = DoubaoAgentDescriptor();
    expect(
      () => descriptor.createDefinition(_context(_MissingCapabilitySource())),
      throwsA(isA<AgentConfigurationException>()),
    );
  });

  test('terminal interrupt is Ctrl+C and fullscreen automation stays off', () {
    const behavior = DoubaoTerminalBehavior();
    expect(behavior.supportsTurnInterrupt, isTrue);
    expect(behavior.interruptPlan.steps, ['\x03']);
    expect(behavior.usesFullScreenInput, isFalse);
    expect(behavior.usesHookSubmitAck, isFalse);
    expect(behavior.usesGridPasteAck, isFalse);
    expect(behavior.inputReadiness, FullscreenInputReadiness.bootFrameOnly);
  });

  test('team, plugin, and hook surfaces stay inert', () {
    const team = DoubaoTeamBehavior();
    expect(team.supportsNativeTeam, isFalse);
    expect(const DoubaoPluginCapability().consumesMarketplaces, isFalse);
    expect(const DoubaoPluginCapability().pluginsSubdir, 'plugins');
    const hook = DoubaoHookWriter();
    expect(hook.pushesBusProtocol, isFalse);
    expect(
      hook.sessionStartStdoutPayload(additionalContext: 'ctx'),
      {
        'hookSpecificOutput': {
          'hookEventName': 'SessionStart',
          'additionalContext': 'ctx',
        },
      },
    );
    expect(const DoubaoNativeCommands().commands, isEmpty);
    expect(const DoubaoMcpCapability(), isA<McpCapability>());
  });
}

AgentBuildContext _context(AgentHostServices services) => AgentBuildContext(
  services: services,
  environment: const EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
);

final class _FakeCapability implements AgentCapability {}

final class _FakeCapabilitySource implements AgentCapabilitySource {
  _FakeCapabilitySource(this._capabilities);

  final List<AgentCapability> _capabilities;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => _capabilities;

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
