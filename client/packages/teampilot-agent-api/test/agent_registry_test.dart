import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('fromDefinitions exposes identity, all and launchable', () {
    final def = _FakeDefinition(const AgentId('fake'));
    final registry = AgentRegistry.fromDefinitions([def]);

    expect(registry.tryGet(const AgentId('fake')), same(def));
    expect(registry.all.map((d) => d.id.value), ['fake']);
    expect(registry.launchable.map((d) => d.id.value), ['fake']);
    expect(registry.defaultId, isNull);
  });

  test('duplicate id throws StateError mentioning both types', () {
    expect(
      () => AgentRegistry.fromDefinitions(const [
        _FakeDefinition(AgentId('fake')),
        _OtherDefinition(AgentId('fake')),
      ]),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Duplicate AgentId fake'),
        ),
      ),
    );
  });

  test('capability resolves by type and missing id returns null', () {
    final cap = const _FakeCapability();
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(const AgentId('fake'), caps: [cap]),
    ]);

    expect(
      registry.capability<_FakeCapability>(const AgentId('fake')),
      same(cap),
    );
    expect(
      registry.capability<_FakeCapability>(const AgentId('missing')),
      isNull,
    );
  });

  test('capabilitiesOf preserves definition order', () {
    final first = const _FakeCapability('first');
    final second = const _FakeCapability('second');
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(
        const AgentId('fake'),
        caps: [first, const _OtherCapability(), second],
      ),
    ]);

    expect(
      registry.capabilitiesOf<_FakeCapability>(const AgentId('fake')),
      [first, second],
    );
  });

  test('withCapability returns definitions in registration order', () {
    final registry = AgentRegistry.fromDefinitions(const [
      _FakeDefinition(AgentId('first'), caps: [_FakeCapability()]),
      _FakeDefinition(AgentId('second')),
      _OtherDefinition(AgentId('third')),
    ]);

    expect(
      registry.withCapability<_FakeCapability>().map((d) => d.id.value),
      ['first'],
    );
    expect(
      registry.withCapability<_OtherCapability>().map((d) => d.id.value),
      ['third'],
    );
  });

  test('defaultId is constructor-only and must be registered', () {
    final registry = AgentRegistry.fromDefinitions(
      const [_FakeDefinition(AgentId('fake'))],
      defaultId: const AgentId('fake'),
    );
    expect(registry.defaultId, const AgentId('fake'));

    expect(
      () => AgentRegistry.fromDefinitions(
        const [_FakeDefinition(AgentId('fake'))],
        defaultId: const AgentId('ghost'),
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('default AgentId ghost is not registered'),
        ),
      ),
    );
  });

  test('require throws UnknownAgentException without a fallback', () {
    final registry = AgentRegistry.fromDefinitions(const [
      _FakeDefinition(AgentId('fake')),
    ]);

    expect(
      () => registry.require(const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
    expect(
      requireAgent(registry, const AgentId('fake')).id.value,
      'fake',
    );
  });

  test('construction materializes capabilities once', () {
    var enumerations = 0;
    final def = _CountingDefinition(
      const AgentId('fake'),
      onEnumerate: () => enumerations++,
    );
    final registry = AgentRegistry.fromDefinitions([def]);

    final a = registry.capability<_FakeCapability>(const AgentId('fake'));
    final b = registry.capability<_FakeCapability>(const AgentId('fake'));
    expect(identical(a, b), isTrue);
    expect(enumerations, 1);
  });

  test('providersOf accepts the transitional identity reference', () {
    final cap = const _FakeCapability();
    final registry = AgentRegistry.fromDefinitions([
      _FakeDefinition(const AgentId('fake'), caps: [cap]),
    ]);

    expect(
      registry.providersOf<_FakeCapability>(const AgentId('fake')),
      [cap],
    );
  });
}

final class _FakeCapability implements AgentCapability {
  const _FakeCapability([this.name = 'fake']);

  final String name;
}

final class _OtherCapability implements AgentCapability {
  const _OtherCapability();
}

final class _FakeDefinition implements AgentDefinition {
  const _FakeDefinition(this._id, {this.caps = const []});

  final AgentId _id;
  final List<AgentCapability> caps;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities => caps;

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Fake',
    icon: 'fake.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _OtherDefinition implements AgentDefinition {
  const _OtherDefinition(this._id);

  final AgentId _id;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities => const [_OtherCapability()];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Other',
    icon: 'other.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'acp'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _CountingDefinition implements AgentDefinition {
  _CountingDefinition(this._id, {required this.onEnumerate});

  final AgentId _id;
  final void Function() onEnumerate;

  @override
  AgentId get id => _id;

  @override
  Iterable<AgentCapability> get capabilities {
    onEnumerate();
    return const [_FakeCapability()];
  }

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Counting',
    icon: 'counting.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
  );

  @override
  AgentUiFactory get ui => const _FakeUiFactory();
}

final class _FakeUiFactory implements AgentUiFactory {
  const _FakeUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async =>
      false;
}
