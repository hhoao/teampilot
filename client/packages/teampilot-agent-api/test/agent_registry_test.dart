import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

final class _FakeCapability implements AgentCapability {
  const _FakeCapability();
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

void main() {
  test('register, tryGet, all and launchable', () {
    final registry = AgentRegistry();
    final def = _FakeDefinition(const AgentId('fake'));
    registry.register(def);
    expect(registry.tryGet(const AgentId('fake')), same(def));
    expect(registry.all.map((d) => d.id.value), ['fake']);
    expect(registry.launchable.length, 1);
  });

  test('duplicate id throws StateError mentioning both types', () {
    final registry = AgentRegistry();
    registry.register(_FakeDefinition(const AgentId('fake')));
    expect(
      () => registry.register(_FakeDefinition(const AgentId('fake'))),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Duplicate AgentId fake'),
        ),
      ),
    );
  });

  test('capability resolves by type from the definition', () {
    final registry = AgentRegistry();
    final cap = const _FakeCapability();
    registry.register(
      _FakeDefinition(const AgentId('fake'), caps: [cap]),
    );
    expect(
      registry.capability<_FakeCapability>(const AgentId('fake')),
      same(cap),
    );
    expect(
      registry.capability<_FakeCapability>(const AgentId('missing')),
      isNull,
    );
  });

  test('defaultId is settable and readable', () {
    final registry = AgentRegistry();
    expect(registry.defaultId, isNull);
    registry.defaultId = const AgentId('fake');
    expect(registry.defaultId, const AgentId('fake'));
  });

  test('requireAgent throws UnknownAgentException without a fallback', () {
    final registry = AgentRegistry();
    expect(
      () => requireAgent(registry, const AgentId('ghost')),
      throwsA(isA<UnknownAgentException>()),
    );
    registry.register(_FakeDefinition(const AgentId('fake')));
    expect(
      requireAgent(registry, const AgentId('fake')).id.value,
      'fake',
    );
  });
}
