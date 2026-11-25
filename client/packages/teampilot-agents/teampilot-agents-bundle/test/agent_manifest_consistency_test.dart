import 'dart:io';

import 'package:test/test.dart';

const _apiPackage = 'teampilot_agent_api';

void main() {
  final bundleDir = Directory.current.path;

  test('generated factory creates every imported agent barrel', () {
    final generated = File(
      '$bundleDir/lib/register_all.g.dart',
    ).readAsStringSync();
    expect(generated, contains('List<api.AgentDefinition> createAgentDefinitions('));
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

    final agentImports = RegExp(
      r"import 'package:(teampilot_agent_[a-z0-9_]+)/[^']+'\s+as a\d+;",
    ).allMatches(generated).where((m) => m.group(1) != _apiPackage).toList();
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
          (name) => name.startsWith('teampilot_agent_') && name != _apiPackage,
        )
        .toSet();
    final depNames =
        RegExp(r'^  (teampilot_agent_[a-z0-9_]+):$', multiLine: true)
            .allMatches(pubspec)
            .map((m) => m.group(1)!)
            .where((name) => name != _apiPackage)
            .toSet();
    expect(importNames, equals(depNames));
  });
}
