import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _infrastructurePackages = {
  'teampilot_agent_api',
  'teampilot_agent_kernel',
  'teampilot_agent_contracts',
  'teampilot_agent_runtime',
};

void main() {
  final bundleDir = Directory.current.path.endsWith('teampilot-agents-bundle')
      ? Directory.current.path
      : 'packages/teampilot-agents/teampilot-agents-bundle';

  test('generated factory creates every imported agent barrel', () {
    final generated = File(
      '$bundleDir/lib/register_all.g.dart',
    ).readAsStringSync();
    expect(
      generated,
      contains('List<api.AgentDefinition> createAgentDefinitions('),
    );
    expect(generated, contains('const common.AgentId builtInDefaultAgentId ='));
    expect(generated, isNot(contains('if (id ==')));
    expect(generated, isNot(contains('registry.register(')));

    final creations = RegExp(
      r'a\d+\.(\w+)\(context\),',
    ).allMatches(generated).map((m) => m.group(1)!).toList();
    expect(
      creations,
      isNotEmpty,
      reason: 'generated file must create at least one agent',
    );
    expect(
      creations.toSet().length,
      creations.length,
      reason: 'each created class must be unique',
    );

    final agentImports =
        RegExp(
              r"import 'package:(teampilot_agent_[a-z0-9_]+)/[^']+'\s+as a\d+;",
            )
            .allMatches(generated)
            .where((m) => !_infrastructurePackages.contains(m.group(1)))
            .toList();
    expect(
      agentImports.length,
      creations.length,
      reason: 'one definition per imported agent barrel',
    );
  });

  test('manifest imports match bundle pubspec agent path deps', () {
    final manifest = File(
      '$bundleDir/lib/agent_manifest.dart',
    ).readAsStringSync();
    final pubspec = File('$bundleDir/pubspec.yaml').readAsStringSync();
    final importNames = RegExp(r"import 'package:([a-z0-9_]+)/")
        .allMatches(manifest)
        .map((m) => m.group(1)!)
        .where(
          (name) =>
              name.startsWith('teampilot_agent_') &&
              !_infrastructurePackages.contains(name),
        )
        .toSet();
    final depNames =
        RegExp(r'^  (teampilot_agent_[a-z0-9_]+):$', multiLine: true)
            .allMatches(pubspec)
            .map((m) => m.group(1)!)
            .where((name) => !_infrastructurePackages.contains(name))
            .toSet();
    expect(importNames, equals(depNames));
  });
}
