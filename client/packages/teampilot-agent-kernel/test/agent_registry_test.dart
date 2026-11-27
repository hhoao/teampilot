import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  test('fromDescriptors builds and snapshots definitions', () {
    final descriptor = _descriptor('fake');
    final registry = AgentRegistry.fromDescriptors(
      [descriptor],
      context: _context,
      defaultId: const AgentId('fake'),
    );

    expect(
      registry.tryGet(const AgentId('fake'))?.manifest,
      descriptor.manifest,
    );
    expect(registry.defaultId, const AgentId('fake'));
    expect(registry.launchable.map((d) => d.id.value), ['fake']);
  });

  test('missing required port fails before descriptor construction', () {
    var constructed = false;
    final descriptor = _TrackingDescriptor(
      onConstruct: () => constructed = true,
    );

    expect(
      () => AgentRegistry.fromDescriptors(
        [descriptor],
        context: AgentBuildContext(
          services: const _FakeHostServices(),
          environment: const EnvironmentRevision(
            planeId: 'home',
            revision: 1,
            rootIdentity: '/test-home',
          ),
        ),
      ),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('required host port _MissingPort'),
        ),
      ),
    );
    expect(constructed, isFalse);
  });

  test('duplicate ids throw with both implementation types', () {
    expect(
      () => AgentRegistry.fromDefinitions([
        _definition('fake', _OtherDefinition.new),
        _definition('fake', _OtherDefinition.new),
      ]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('Duplicate AgentId fake'),
        ),
      ),
    );
  });

  test('default id must be registered', () {
    expect(
      () => AgentRegistry.fromDefinitions([
        _definition('fake', _FakeDefinition.new),
      ], defaultId: const AgentId('ghost')),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('default AgentId ghost is not registered'),
        ),
      ),
    );
  });

  test('descriptor and definition manifests must match', () {
    final descriptor = _MismatchedDescriptor();

    expect(
      () => AgentRegistry.fromDescriptors([descriptor], context: _context),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('manifest mismatch'),
        ),
      ),
    );
  });

  test('missing exactlyOne capability fails construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('_FakeCapability'),
        ),
      ),
    );
  });

  test('duplicate exactlyOne capability fails construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('_FakeCapability'),
        ),
      ),
    );
  });

  test('orderedMany capabilities preserve definition order', () {
    final first = const _FakeCapability('first');
    final second = const _FakeCapability('second');
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(cardinality: CapabilityCardinality.orderedMany),
      capabilities: [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        first,
        second,
      ],
    );
    final registry = AgentRegistry.fromDefinitions([definition]);

    expect(registry.capabilitiesOf<_FakeCapability>(const AgentId('fake')), [
      first,
      second,
    ]);
  });

  test('protocol capability set must match manifest', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [_FakeTransportCapability(), _FakeCapability()],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('protocol'),
        ),
      ),
    );
  });

  test('duplicate protocol capabilities fail construction', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: const [
        _FakeProtocolCapability(),
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('duplicate protocol'),
        ),
      ),
    );
  });

  test('transport capability set must match manifest', () {
    final definition = _FakeDefinition(
      const AgentId('fake'),
      _manifest(),
      capabilities: [
        _FakeProtocolCapability(),
        _FakeTransportCapability(
          launches: {
            ProtocolTransportPair(
              protocol: AgentProtocol.acp,
              transport: ExecutionTransport.sshExec,
            ),
          },
        ),
        _FakeCapability(),
      ],
    );

    expect(
      () => AgentRegistry.fromDefinitions([definition]),
      throwsA(
        isA<AgentConfigurationException>().having(
          (e) => e.message,
          'message',
          contains('transport'),
        ),
      ),
    );
  });

  test('capabilities are enumerated once and reused', () {
    var enumerations = 0;
    final definition = _CountingDefinition(
      const AgentId('fake'),
      onEnumerate: () => enumerations++,
    );
    final registry = AgentRegistry.fromDefinitions([definition]);

    final a = registry.capability<_FakeCapability>(const AgentId('fake'));
    final b = registry.capability<_FakeCapability>(const AgentId('fake'));

    expect(identical(a, b), isTrue);
    expect(enumerations, 1);
  });

  test('unknown id throws without fallback', () {
    final registry = AgentRegistry.fromDefinitions([
      _definition('fake', _FakeDefinition.new),
    ]);

    expect(
      () => registry.require(const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
  });
}

final _context = AgentBuildContext(
  services: _FakeHostServices(),
  environment: EnvironmentRevision(
    planeId: 'home',
    revision: 1,
    rootIdentity: '/test-home',
  ),
);

AgentDescriptor _descriptor(String id) =>
    _FakeDescriptor(AgentId(id), _manifest());

typedef _DefinitionFactory = AgentDefinition Function(AgentId, AgentManifest);

AgentDefinition _definition(String id, _DefinitionFactory factory) =>
    factory(AgentId(id), _manifest());

final class _FakeHostServices implements AgentHostServices {
  const _FakeHostServices();

  @override
  bool supports(Type port) => port == _FakeHostServices;
}

final class _FakeDescriptor implements AgentDescriptor {
  const _FakeDescriptor(this.id, this.manifest);

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, manifest);
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(
    this.id,
    this.manifest, {
    List<AgentCapability>? capabilities,
  }) : _capabilities = capabilities;

  @override
  final AgentId id;
  @override
  final AgentManifest manifest;
  final List<AgentCapability>? _capabilities;

  @override
  List<AgentCapability> get capabilities =>
      _capabilities ??
      const [
        _FakeProtocolCapability(),
        _FakeTransportCapability(),
        _FakeCapability(),
      ];
}

final class _TrackingDescriptor implements AgentDescriptor {
  const _TrackingDescriptor({required this.onConstruct});

  final void Function() onConstruct;

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest(requiredPorts: const {_MissingPort});

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) {
    onConstruct();
    return _FakeDefinition(id, manifest);
  }
}

final class _MissingPort implements AgentHostServices {
  @override
  bool supports(Type port) => false;
}

final class _MismatchedDescriptor implements AgentDescriptor {
  const _MismatchedDescriptor();

  @override
  AgentId get id => const AgentId('fake');

  @override
  AgentManifest get manifest => _manifest();

  @override
  ExecutablePolicy createExecutablePolicy() => const ExecutablePolicy(
    defaultExecutableName: 'fake-bin',
    preferencesPathKey: 'fakeExecutable',
    labelKey: 'fake',
  );

  @override
  AgentDefinition createDefinition(AgentBuildContext context) =>
      _FakeDefinition(id, _manifest(flavorId: 'different'));
}

final class _OtherDefinition extends _FakeDefinition {
  const _OtherDefinition(super.id, super.manifest);
}

final class _CountingDefinition implements AgentDefinition {
  _CountingDefinition(this.id, {required this.onEnumerate});

  @override
  final AgentId id;
  final void Function() onEnumerate;

  @override
  AgentManifest get manifest => _manifest();

  @override
  List<AgentCapability> get capabilities {
    onEnumerate();
    return const [
      _FakeProtocolCapability(),
      _FakeTransportCapability(),
      _FakeCapability(),
    ];
  }
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability([this.name = 'fake']);

  final String name;
}

final class _FakeProtocolCapability implements ProtocolCapability {
  const _FakeProtocolCapability();

  @override
  AgentProtocol get protocol => AgentProtocol.acp;
}

final class _FakeTransportCapability implements TransportCapability {
  const _FakeTransportCapability({this.launches});

  final Set<ProtocolTransportPair>? launches;

  @override
  Set<ProtocolTransportPair> get supportedLaunches =>
      launches ??
      {
        ProtocolTransportPair(
          protocol: AgentProtocol.acp,
          transport: ExecutionTransport.localPipe,
        ),
      };
}

AgentManifest _manifest({
  String flavorId = 'fake',
  CapabilityCardinality cardinality = CapabilityCardinality.exactlyOne,
  Set<Type> requiredPorts = const {_FakeHostServices},
}) => AgentManifest(
  engineId: 'fake-engine',
  flavorId: flavorId,
  supportedAgentVersions: const {'1.0.0'},
  supportedProtocols: const {AgentProtocol.acp},
  supportedTransports: const {ExecutionTransport.localPipe},
  compatibleLaunches: {
    ProtocolTransportPair(
      protocol: AgentProtocol.acp,
      transport: ExecutionTransport.localPipe,
    ),
  },
  requiredPorts: requiredPorts,
  capabilities: [
    CapabilitySpec(
      key: const CapabilityKey<_FakeCapability>(),
      cardinality: cardinality,
      stage: CapabilityStage.start,
      roles: const {ProductRole.simple},
    ),
  ],
  metadata: const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    usageCategory: 'cli',
  ),
);
