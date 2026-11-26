import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void expectPureDartDependencyClosure({required String packageName}) {
  final configFile = File('.dart_tool/package_config.json');
  final config =
      jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final packages = <String, Map<String, dynamic>>{
    for (final entry
        in (config['packages'] as List<Object?>).cast<Map<String, dynamic>>())
      entry['name'] as String: entry,
  };
  final allowedAgentPackages = {
    packageName,
    'teampilot_agent_contracts',
    'teampilot_agent_kernel',
    'teampilot_common',
  };
  const forbiddenPackages = {
    'dartssh2',
    'flutter_alacritty',
    'flutter_pty',
    'flutter_pty_new',
    'teampilot',
    'teampilot_agents_bundle',
  };
  final pending = [packageName];
  final visited = <String>{};
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (!visited.add(name)) continue;
    final package = packages[name];
    expect(
      package,
      isNotNull,
      reason: '$name is missing from the resolved graph',
    );
    final root = configFile.absolute.uri.resolve(package!['rootUri'] as String);
    final pubspec = File.fromUri(
      Uri.directory(root.toFilePath()).resolve('pubspec.yaml'),
    );
    final source = pubspec.readAsStringSync();
    expect(
      source.contains('sdk: flutter'),
      isFalse,
      reason: '$name pulls a Flutter SDK package into the pure-Dart graph',
    );
    expect(
      forbiddenPackages.contains(name) ||
          (name.startsWith('teampilot_agent_') &&
              !allowedAgentPackages.contains(name)),
      isFalse,
      reason: '$name crosses the pure-Dart package boundary',
    );
    pending.addAll(_productionDependencies(source));
  }
}

Iterable<String> _productionDependencies(String pubspec) sync* {
  var inDependencies = false;
  for (final line in const LineSplitter().convert(pubspec)) {
    if (line == 'dependencies:') {
      inDependencies = true;
      continue;
    }
    if (!inDependencies) continue;
    if (RegExp(r'^\S').hasMatch(line)) break;
    final match = RegExp(r'^  ([A-Za-z0-9_]+):').firstMatch(line);
    if (match != null) yield match.group(1)!;
  }
}
