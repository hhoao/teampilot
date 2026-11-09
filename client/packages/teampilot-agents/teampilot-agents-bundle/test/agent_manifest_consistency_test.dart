import 'dart:io';

import 'package:test/test.dart';

const _apiPackage = 'teampilot_agent_api';

void main() {
  final bundleDir = Directory.current.path;

  test('generated registry registers exactly the annotated agents', () {
    final generated = File('$bundleDir/lib/register_all.g.dart').readAsStringSync();
    expect(generated, contains('void registerAllAgents('));
    expect(generated, contains('registry.register(a0.ClaudeAgentDefinition(context));'));
    expect(generated, contains("registry.defaultId = const common.AgentId('claude');"));
    expect(generated, isNot(contains('if (id ==')));
  });

  test('manifest imports match bundle pubspec agent path deps', () {
    final manifest =
        File('$bundleDir/lib/agent_manifest.dart').readAsStringSync();
    final pubspec = File('$bundleDir/pubspec.yaml').readAsStringSync();
    final importNames = RegExp(r"import 'package:([a-z0-9_]+)/")
        .allMatches(manifest)
        .map((m) => m.group(1)!)
        .where((name) =>
            name.startsWith('teampilot_agent_') && name != _apiPackage)
        .toSet();
    final depNames = RegExp(r'^  (teampilot_agent_[a-z0-9_]+):$', multiLine: true)
        .allMatches(pubspec)
        .map((m) => m.group(1)!)
        .where((name) => name != _apiPackage)
        .toSet();
    expect(importNames, equals(depNames));
  });
}
