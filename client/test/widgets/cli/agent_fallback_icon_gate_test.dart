import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/widgets/cli/agent_catalog_scope.dart';
import 'package:teampilot/widgets/cli/cli_brand_icon.dart';

import '../../support/kernel_agent_definition.dart';

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  test('every registered agent declares a resolvable fallback icon', () {
    for (final definition in AgentCatalog.instance.registry.all) {
      final key = definition.manifest.metadata.fallbackIconKey;
      expect(key, isNotNull, reason: '${definition.id.value} has no fallback');
      expect(
        agentFallbackIcon(definition.id, registry: AgentCatalog.instance),
        isNotNull,
        reason: '${definition.id.value} has an unknown fallback key "$key"',
      );
    }
  });

  test('cliToolIconData resolves metadata fallback semantics', () {
    for (final id in AgentCatalog.instance.builtInIds) {
      expect(
        cliToolIconData(id, registry: AgentCatalog.instance),
        agentFallbackIcon(id, registry: AgentCatalog.instance),
      );
    }
  });

  test('unknown identities and keys fall back to the terminal icon', () {
    const unknown = AgentId('no-such-agent');
    expect(agentFallbackIcon(unknown, registry: AgentCatalog.instance), isNull);
    expect(
      cliToolIconData(unknown, registry: AgentCatalog.instance),
      Icons.terminal_outlined,
    );

    const unknownIcon = AgentId('unknown-icon');
    final catalog = AgentCatalog()
      ..configureForTestWithDefinitions(const [
        TestKernelAgentDefinition(
          id: unknownIcon,
          metadata: kernel.AgentMetadata(
            displayName: 'Unknown',
            icon: 'unknown.svg',
            usageCategory: 'cli',
            fallbackIconKey: 'not-a-host-icon',
          ),
        ),
      ]);
    expect(catalog.tryGet(unknownIcon), isNotNull);
    expect(agentFallbackIcon(unknownIcon, registry: catalog), isNull);
    expect(
      cliToolIconData(unknownIcon, registry: catalog),
      Icons.terminal_outlined,
    );
  });

  testWidgets('CliBrandIcon resolves fallback metadata from catalog scope', (
    tester,
  ) async {
    const id = AgentId('scoped-icon');
    final catalog = AgentCatalog()
      ..configureForTestWithDefinitions(const [
        TestKernelAgentDefinition(
          id: id,
          metadata: kernel.AgentMetadata(
            displayName: 'Scoped',
            icon: 'scoped.svg',
            usageCategory: 'cli',
            iconKey: 'scoped',
            fallbackIconKey: 'sparkle',
          ),
        ),
      ]);

    await tester.pumpWidget(
      MaterialApp(
        home: AgentCatalogScope(
          registry: catalog,
          child: const CliBrandIcon(cli: id),
        ),
      ),
    );

    expect(cliBrandIconKey(id, registry: catalog), 'scoped');
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
  });

  testWidgets('CliBrandIcon prefers an explicit definition over scope', (
    tester,
  ) async {
    const id = AgentId('definition-icon');
    const definition = TestKernelAgentDefinition(
      id: id,
      metadata: kernel.AgentMetadata(
        displayName: 'Definition',
        icon: 'definition.svg',
        usageCategory: 'cli',
        iconKey: 'definition',
        fallbackIconKey: 'bolt',
      ),
    );
    final catalog = AgentCatalog()
      ..configureForTestWithDefinitions(const [
        TestKernelAgentDefinition(
          id: id,
          metadata: kernel.AgentMetadata(
            displayName: 'Scoped',
            icon: 'scoped.svg',
            usageCategory: 'cli',
            iconKey: 'scoped',
            fallbackIconKey: 'sparkle',
          ),
        ),
      ]);

    await tester.pumpWidget(
      MaterialApp(
        home: AgentCatalogScope(
          registry: catalog,
          child: const CliBrandIcon(cli: id, definition: definition),
        ),
      ),
    );

    expect(
      cliBrandIconKey(id, registry: catalog, definition: definition),
      'definition',
    );
    expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
  });
}
