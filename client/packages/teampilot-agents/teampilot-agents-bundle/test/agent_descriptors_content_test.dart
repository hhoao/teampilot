import 'dart:io';

import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agents_bundle/teampilot_agents_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

const _expectedIds = [
  'antigravity',
  'claude',
  'codebuddy',
  'codex',
  'copilot',
  'cursor',
  'doubao',
  'flashskyai',
  'gemini',
  'grok',
  'opencode',
  'qoder',
  'qoder-cn',
];

void main() {
  final bundleDir = Directory.current.path.endsWith('teampilot-agents-bundle')
      ? Directory.current
      : Directory('packages/teampilot-agents/teampilot-agents-bundle');
  final generated = File(
    '${bundleDir.path}/lib/agent_descriptors.g.dart',
  ).readAsStringSync();

  test(
    'descriptor catalog is deterministic and complete for discovered agents',
    () {
      final creations = RegExp(
        r'a\d+\.(\w+)\(\),',
      ).allMatches(generated).map((match) => match.group(1)!).toList();
      final idBlock = RegExp(
        r'builtInDescriptorAgentIds = <common\.AgentId>\[([\s\S]*?)\];',
      ).firstMatch(generated)!.group(1)!;
      final ids = RegExp(
        r"common\.AgentId\('([^']+)'\)",
      ).allMatches(idBlock).map((match) => match.group(1)!).toList();

      expect(creations, hasLength(_expectedIds.length));
      expect(creations, contains('ClaudeAgentDescriptor'));
      expect(ids, orderedEquals(_expectedIds));
      expect(ids, orderedEquals([...ids]..sort()));
      expect(ids.toSet().length, ids.length);
      expect(creations.length, ids.length);
    },
  );

  test('generated registry constructs all thirteen definitions', () {
    final registry = createAgentRegistry(
      AgentBuildContext(
        services: const _CapabilitySource(),
        environment: const EnvironmentRevision(
          planeId: 'home',
          revision: 1,
          rootIdentity: '/test-home',
        ),
      ),
    );

    expect(
      registry.all.map((definition) => definition.id.value),
      orderedEquals(_expectedIds),
    );
    expect(registry.defaultId, const AgentId('claude'));
    for (final id in _expectedIds) {
      expect(
        registry.capabilitiesOf<TransportCapability>(AgentId(id)),
        hasLength(1),
      );
    }
  });

  test('registry factory uses the kernel context and manifest default', () {
    expect(generated, contains('kernel.AgentRegistry createAgentRegistry('));
    expect(generated, contains('kernel.AgentBuildContext context'));
    expect(generated, contains('kernel.AgentRegistry.fromDescriptors('));
    expect(generated, contains('createAgentDescriptors(),'));
    expect(generated, contains('context: context,'));
    expect(generated, contains('defaultId: builtInDescriptorDefaultAgentId,'));
    expect(
      generated,
      contains('runtime.AgentRuntime createBuiltInAgentRuntime('),
    );
    expect(generated, contains('environment: context.environment,'));
    expect(generated, contains("common.AgentId('claude');"));
  });

  test('descriptor imports stay inside bundle dependency barrels', () {
    final imports = RegExp(
      r"import 'package:([^/]+)/([^']+)'",
    ).allMatches(generated);
    expect(imports, isNotEmpty);
    for (final import in imports) {
      final package = import.group(1)!;
      final path = import.group(2)!;
      expect(package, isNot('teampilot'));
      expect(path, isNot(startsWith('src/')));
      if (package.startsWith('teampilot_agent_')) {
        expect(
          path,
          anyOf('teampilot_agent_kernel.dart', startsWith('teampilot_agent_')),
        );
      }
    }
  });

  test('bundle barrel exports both generated migration catalogs', () {
    final barrel = File(
      '${bundleDir.path}/lib/teampilot_agents_bundle.dart',
    ).readAsStringSync();
    expect(barrel, contains("export 'agent_descriptors.g.dart';"));
    expect(barrel, contains("export 'register_all.g.dart';"));
    expect(barrel, isNot(contains("export 'built_in_capabilities.dart'")));
  });
}

final class _CapabilitySource implements AgentCapabilitySource {
  const _CapabilitySource();

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) => const [];

  @override
  bool supports(Type port) => port == AgentCapabilitySource;
}
