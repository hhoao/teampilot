import 'dart:io';

import 'package:test/test.dart';

/// Statically enforces the 1B dependency-direction invariants from the
/// design spec (§1/§5): common stays pure Dart, agent packages never reach
/// into the app, never import each other, and the container stays pure.
void main() {
  final container = Directory('..');
  final commonLib = Directory('../../teampilot-common/lib');

  List<File> dartFilesUnder(Directory dir) => dir
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  Set<String> agentDirs() => container
      .listSync()
      .whereType<Directory>()
      .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
      .where((name) => name.startsWith('teampilot-agent-'))
      .toSet();

  test('teampilot-common is pure Dart (no flutter imports)', () {
    final files = dartFilesUnder(commonLib);
    expect(files, isNotEmpty, reason: 'common/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"]package:flutter/""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} imports Flutter; common must stay pure Dart',
      );
    }
  });

  test('agent packages never import the app package', () {
    final dirs = agentDirs();
    expect(dirs, isNotEmpty, reason: 'expected at least one agent package');
    for (final dir in dirs) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        expect(
          RegExp(r"import\s+'package:teampilot/").hasMatch(source),
          isFalse,
          reason: '${file.path} imports package:teampilot/ (app)',
        );
      }
    }
  });

  test('agent packages do not import other agent packages', () {
    final packageNames = agentDirs()
        .map((dir) => dir.replaceAll('-', '_'))
        .toSet();
    for (final dir in agentDirs()) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      final self = dir.replaceAll('-', '_');
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        for (final match in RegExp(
          r"import\s+'package:(teampilot_agent_[a-z0-9_]+)/",
        ).allMatches(source)) {
          final imported = match.group(1)!;
          expect(
            packageNames.contains(imported) && imported != self,
            isFalse,
            reason: '${file.path} imports another agent package $imported',
          );
        }
      }
    }
  });

  test('teampilot-agents container holds only packages (no package files)', () {
    for (final name in const ['pubspec.yaml', 'build.yaml']) {
      expect(
        File('../$name').existsSync(),
        isFalse,
        reason: 'container must not contain $name',
      );
    }
    expect(
      Directory('../lib').existsSync(),
      isFalse,
      reason: 'container must not contain lib/',
    );
  });

  test('teampilot-agent-api never imports the app package', () {
    final apiLib = Directory('../../teampilot-agent-api/lib');
    final files = dartFilesUnder(apiLib);
    expect(files, isNotEmpty, reason: 'api/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"]package:teampilot/""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} imports package:teampilot/ (app)',
      );
    }
    // api must also stay free of any *other* `teampilot_agent_*` package so
    // the api -> agent direction can never form a cycle. Self-imports through
    // its own barrel are allowed (the package is not another agent package).
    final otherAgentImport = RegExp(
      r"""(?:import|export)\s+['"]package:(teampilot_agent_[^/'"]+)/""",
    );
    for (final file in files) {
      final source = file.readAsStringSync();
      final others = otherAgentImport
          .allMatches(source)
          .where((m) => m.group(1) != 'teampilot_agent_api');
      expect(
        others,
        isEmpty,
        reason:
            '${file.path} imports another teampilot_agent_* package '
            '(api must only use relative imports)',
      );
    }
  });

  test('teampilot-common never imports the app package', () {
    final files = dartFilesUnder(commonLib);
    expect(files, isNotEmpty, reason: 'common/lib must contain dart sources');
    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        RegExp(
          r"""(?:import|export)\s+['"]package:teampilot/""",
        ).hasMatch(source),
        isFalse,
        reason: '${file.path} imports package:teampilot/ (app)',
      );
    }
  });

  test('teampilot-common only imports in-repo pure-Dart packages', () {
    // `path` and `equatable` are pure Dart and are declared dependencies of
    // common; everything else must stay in-repo.
    const allowed = {
      'ai_message_core',
      'teampilot_common',
      'path',
      'equatable',
    };
    final pattern = RegExp(
      r"""(?:import|export|part)\s+['"]package:([^/'"]+)/""",
    );
    for (final file in dartFilesUnder(commonLib)) {
      for (final match in pattern.allMatches(file.readAsStringSync())) {
        final name = match.group(1)!;
        expect(
          allowed.contains(name),
          isTrue,
          reason:
              '${file.path} imports package:$name/ ; common may only '
              'depend on in-repo pure-Dart packages (${allowed.join(', ')})',
        );
      }
    }
  });

  test('agent packages never import the app-side port adapter', () {
    final dirs = agentDirs();
    expect(dirs, isNotEmpty, reason: 'expected at least one agent package');
    for (final dir in dirs) {
      final lib = Directory('../$dir/lib');
      if (!lib.existsSync()) continue;
      for (final file in dartFilesUnder(lib)) {
        final source = file.readAsStringSync();
        expect(
          RegExp(
            r"""(?:import|export)\s+['"]package:teampilot/.*agent_ports""",
          ).hasMatch(source),
          isFalse,
          reason:
              '${file.path} imports the app-side port adapter; agent '
              'packages must depend only on the api port interface',
        );
      }
    }
  });
}
