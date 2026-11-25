import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test(
    'AppAgentRegistry registers every generated agent with a complete context',
    () {
      final app = AppAgentRegistry();
      app.configureForTestWithNoopPorts();
      expect(app.registry.all.map((d) => d.id.value), contains('claude'));
      expect(
        app.capability<TerminalBehaviorCapability>('claude'),
        isA<TerminalBehaviorCapability>(),
      );
    },
  );

  test('configureForTestWithDefinitions owns the full registry content', () {
    final app = AppAgentRegistry();
    app.configureForTestWithDefinitions(const [_TestDefinition()]);
    expect(app.registry.all.map((d) => d.id.value), ['test-only']);
    expect(app.metadata('test-only')?.displayName, 'Test Only');
  });

  test('failed configuration can be retried with valid definitions', () {
    final app = AppAgentRegistry();
    final definition = _TestDefinition();

    expect(
      () => app.configureForTestWithDefinitions(const [
        _TestDefinition(),
        _TestDefinition(),
      ]),
      throwsA(isA<StateError>()),
    );
    expect(app.registry.all, isEmpty);

    app.configureForTestWithDefinitions([definition]);

    expect(app.registry.tryGet(const AgentId('test-only')), same(definition));
    expect(app.metadata('test-only')?.displayName, 'Test Only');
  });

  test(
    'generated definitions build every built-in agent with metadata',
    () {
      final app = AppAgentRegistry();
      app.configureForTestWithNoopPorts();
      // The configured registry must match the compile-time identity list; a
      // generated agent that fails to register would otherwise be invisible
      // until a lookup returns null at runtime.
      expect(
        {for (final d in app.registry.all) d.id.value},
        {for (final id in app.builtInIds) id.value},
      );
      expect(app.registry.all.length, app.builtInIds.length);
      for (final d in app.registry.all) {
        expect(d.metadata.displayName, isNotEmpty, reason: d.id.value);
        expect(d.metadata.iconKey, isNotNull, reason: '${d.id.value} iconKey');
        expect(
          d.metadata.usageColor,
          isNotNull,
          reason: '${d.id.value} usageColor',
        );
      }
    },
  );

  test('kDefaultAgentId matches the generated registry defaultId', () {
    final app = AppAgentRegistry();
    app.configureForTestWithNoopPorts();
    expect(app.registry.defaultId?.value, kDefaultAgentId.value);
    expect(app.builtInIds, contains(kDefaultAgentId));
  });
}

final class _TestDefinition implements AgentDefinition {
  const _TestDefinition();

  @override
  AgentId get id => const AgentId('test-only');

  @override
  Iterable<AgentCapability> get capabilities => const [];

  @override
  AgentMetadata get metadata => const AgentMetadata(
    displayName: 'Test Only',
    icon: 'test-only.svg',
    hookSupport: {},
    providerPersistenceStrategy: 'default',
    usageCategory: 'cli',
    transport: {'pty'},
    iconKey: 'test-only',
    usageColor: 0xFF000001,
  );

  @override
  AgentUiFactory get ui => const _TestUiFactory();
}

final class _TestUiFactory implements AgentUiFactory {
  const _TestUiFactory();

  @override
  Widget buildProviderFormSection(BuildContext context) =>
      const SizedBox.shrink();

  @override
  Future<bool> showLoginDialog(
    BuildContext context, {
    required String executable,
  }) async => false;
}
