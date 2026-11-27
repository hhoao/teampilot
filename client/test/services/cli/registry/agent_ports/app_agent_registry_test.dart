import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/teampilot_common.dart';

import '../../../../support/kernel_agent_definition.dart';

kernel.AgentMetadata _testMetadata() => const kernel.AgentMetadata(
  displayName: 'Test Only',
  icon: 'test-only.svg',
  usageCategory: 'cli',
  iconKey: 'test-only',
  usageColor: 0xFF000001,
);

void main() {
  test(
    'AgentCatalog registers every generated agent with a complete context',
    () {
      final app = AgentCatalog();
      app.configureForTestWithNoopPorts();
      expect(app.registry.all.map((d) => d.id.value), contains('claude'));
      expect(
        app.capability<TerminalBehaviorCapability>(const AgentId('claude')),
        isA<TerminalBehaviorCapability>(),
      );
    },
  );

  test('configureForTestWithDefinitions owns the full registry content', () {
    final app = AgentCatalog();
    app.configureForTestWithDefinitions([
      TestKernelAgentDefinition(
        id: AgentId('test-only'),
        metadata: _testMetadata(),
      ),
    ]);
    expect(app.registry.all.map((d) => d.id.value), ['test-only']);
    expect(app.metadata(const AgentId('test-only'))?.displayName, 'Test Only');
  });

  test('failed configuration can be retried with valid definitions', () {
    final app = AgentCatalog();
    final definition = TestKernelAgentDefinition(
      id: const AgentId('test-only'),
      metadata: _testMetadata(),
    );

    expect(
      () => app.configureForTestWithDefinitions([
        TestKernelAgentDefinition(
          id: const AgentId('test-only'),
          metadata: _testMetadata(),
        ),
        TestKernelAgentDefinition(
          id: const AgentId('test-only'),
          metadata: _testMetadata(),
        ),
      ]),
      throwsA(isA<kernel.AgentConfigurationException>()),
    );
    expect(app.registry.all, isEmpty);

    app.configureForTestWithDefinitions([definition]);

    expect(app.registry.tryGet(const AgentId('test-only')), same(definition));
    expect(app.metadata(const AgentId('test-only'))?.displayName, 'Test Only');
  });

  test('generated definitions build every built-in agent with metadata', () {
    final app = AgentCatalog();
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
      expect(d.manifest.metadata.displayName, isNotEmpty, reason: d.id.value);
      expect(
        d.manifest.metadata.iconKey,
        isNotNull,
        reason: '${d.id.value} iconKey',
      );
      expect(
        d.manifest.metadata.usageColor,
        isNotNull,
        reason: '${d.id.value} usageColor',
      );
    }
  });

  test('kDefaultAgentId matches the generated registry defaultId', () {
    final app = AgentCatalog();
    app.configureForTestWithNoopPorts();
    expect(app.registry.defaultId?.value, kDefaultAgentId.value);
    expect(app.builtInIds, contains(kDefaultAgentId));
  });
}
