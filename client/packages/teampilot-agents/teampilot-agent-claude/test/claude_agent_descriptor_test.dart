import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

void main() {
  test('Claude descriptor builds a complete launch catalog', () {
    const descriptor = ClaudeAgentDescriptor();
    final contributed = _FakeCapability();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(_FakeCapabilitySource(contributed)),
      defaultId: const AgentId('claude'),
    );

    final definition = registry.require(const AgentId('claude'));
    expect(definition.manifest, descriptor.manifest);
    expect(
      definition.capabilities.whereType<ProtocolCapability>().map(
        (c) => c.protocol,
      ),
      containsAll([
        AgentProtocol.acp,
        AgentProtocol.tui,
        AgentProtocol.headless,
      ]),
    );
    expect(
      definition.capabilities.whereType<TransportCapability>(),
      hasLength(1),
    );
    expect(definition.capabilities, contains(contributed));
    expect(
      definition.capabilities.whereType<ClaudeAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeHeadlessCapability>(),
      hasLength(1),
    );
    expect(descriptor.createExecutablePolicy().defaultExecutableName, 'claude');
  });

  test('Claude descriptor ignores host-contributed execution duplicates', () {
    const descriptor = ClaudeAgentDescriptor();
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context(_FakeCapabilitySource(const ClaudeAcpCapability())),
      defaultId: descriptor.id,
    );

    final definition = registry.require(descriptor.id);
    expect(
      definition.capabilities.whereType<ClaudeAcpCapability>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeTerminalBehavior>(),
      hasLength(1),
    );
    expect(
      definition.capabilities.whereType<ClaudeHeadlessCapability>(),
      hasLength(1),
    );
  });

  test('Claude descriptor fails closed without its host capability source', () {
    expect(
      () => const ClaudeAgentDescriptor().createDefinition(
        _context(_MissingCapabilitySource()),
      ),
      throwsA(isA<AgentConfigurationException>()),
    );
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
  const _FakeCapabilitySource(this.capability);

  final AgentCapability capability;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => [capability];

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}

final class _MissingCapabilitySource implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}
