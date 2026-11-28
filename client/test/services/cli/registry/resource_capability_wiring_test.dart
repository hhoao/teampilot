import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

Iterable<kernel.AgentDefinition> _launchable(AgentCapabilityCatalog registry) =>
    registry.launchable;

Set<String> _expectedPromptProviderIds(AgentId cli) {
  return {cli.value, workspaceBaseInfoProviderId};
}

void main() {
  test('every launchable CLI wires all resource target capabilities', () {
    final registry = AgentCatalog.instance;

    for (final definition in _launchable(registry)) {
      final cli = definition.id;
      expect(
        registry.capability<PromptCapability>(cli),
        isNotNull,
        reason: '${cli.value} prompt target',
      );
      expect(
        registry.capability<SkillCapability>(cli),
        isNotNull,
        reason: '${cli.value} skill target',
      );
      expect(
        registry.capability<McpCapability>(cli),
        isNotNull,
        reason: '${cli.value} MCP target',
      );
      expect(
        registry.capability<HookCapability>(cli),
        isNotNull,
        reason: '${cli.value} hook target',
      );
    }
  });

  test(
    'real CLI registry exposes each built-in prompt as a source provider',
    () {
      final registry = AgentCatalog.instance;

      for (final definition in _launchable(registry)) {
        final providers = registry
            .providersOf<PromptContributionProvider>(definition.id)
            .toList();
        final expectedIds = _expectedPromptProviderIds(definition.id);
        expect(
          providers,
          hasLength(expectedIds.length),
          reason: '${definition.id.value} prompt provider count',
        );
        expect(
          providers.map((provider) => provider.providerId).toSet(),
          expectedIds,
          reason: '${definition.id.value} prompt provider ids',
        );
        expect(
          providers,
          contains(same(registry.capability<PromptCapability>(definition.id))),
          reason: '${definition.id.value} target/provider capability identity',
        );
      }
    },
  );

  test(
    'provider lookup keeps dynamic resource providers out of CLI definitions',
    () {
      final registry = AgentCatalog.instance;

      for (final definition in _launchable(registry)) {
        final set = ResourceProviderSet.fromRegistryAndInjected(
          cli: definition.id,
          registry: registry,
        );
        expect(
          set.prompts.map((provider) => provider.providerId).toSet(),
          _expectedPromptProviderIds(definition.id),
          reason: definition.id.value,
        );
        expect(
          registry.providersOf<SkillContributionProvider>(definition.id),
          isEmpty,
          reason: '${definition.id.value} dynamic skill providers',
        );
        expect(
          registry.providersOf<McpContributionProvider>(definition.id),
          isEmpty,
          reason: '${definition.id.value} dynamic MCP providers',
        );
        expect(
          registry.providersOf<HookContributionProvider>(definition.id),
          isEmpty,
          reason: '${definition.id.value} dynamic hook providers',
        );
      }
    },
  );
}
