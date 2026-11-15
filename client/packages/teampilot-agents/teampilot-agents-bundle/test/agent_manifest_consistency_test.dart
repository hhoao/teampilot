import 'dart:io';

import 'package:test/test.dart';

const _apiPackage = 'teampilot_agent_api';

void main() {
  final bundleDir = Directory.current.path;

  test('generated registry registers every imported agent barrel', () {
    final generated = File(
      '$bundleDir/lib/register_all.g.dart',
    ).readAsStringSync();
    expect(generated, contains('void registerAllAgents('));
    expect(generated, contains('registry.defaultId = const common.AgentId('));
    expect(generated, isNot(contains('if (id ==')));

    // alias-agnostic: collect registered class names via aN.Xxx(context).
    final registrations = RegExp(
      r'registry\.register\(a\d+\.(\w+)\(context\)\);',
    ).allMatches(generated).map((m) => m.group(1)!).toList();
    expect(
      registrations,
      isNotEmpty,
      reason: 'generated file must register at least one agent',
    );
    expect(
      registrations.toSet().length,
      registrations.length,
      reason: 'each registered class must be unique',
    );

    // Each agent barrel import (as aN) maps to exactly one registration.
    // `\s+` tolerates dart format folding a long import across lines.
    final agentImports = RegExp(
      r"import 'package:(teampilot_agent_[a-z0-9_]+)/[^']+'\s+as a\d+;",
    ).allMatches(generated).where((m) => m.group(1) != _apiPackage).toList();
    expect(
      agentImports.length,
      registrations.length,
      reason: 'one register() per imported agent barrel',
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
