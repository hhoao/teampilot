// ignore_for_file: avoid_print
//
// CliTool → AgentId 端局收敛的成本报告（只读，不改任何文件）。
//
// 用法（在 client/ 下）：
//   dart run tool/clitool_endgame_report.dart
//
// 用途：Spec 10 系列把 per-CLI 行为迁到 AgentId / agent 包后，CliTool 枚举是
// 最后要删的 legacy 类型。这个脚本量化「删枚举」还差多少机械替换，让端局进度
// 可追踪（手测的数字很快过时）。只统计独立的 `CliTool` 标识符，不把
// `CliToolRegistry` / `CliToolDefinition` 等类名算进去。

import 'dart:convert';
import 'dart:io';

const _agentNames = <String>[
  'claude',
  'codex',
  'cursor',
  'opencode',
  'gemini',
  'codebuddy',
  'antigravity',
  'qoder',
  'qoderCn',
  'grok',
  'flashskyai',
];

// Enum-only static APIs that must be replaced before the enum can be deleted.
// (`.name` / `.index` on a CliTool receiver are not counted by a bare regex —
// that matches every member access and is pure noise. Spec 10.33 already drove
// `cli.name` as a display name to zero.)
const _enumApis = <String>['tryParse', 'parse', 'decode', 'values'];

void main() {
  final lib = Directory('lib');
  if (!lib.existsSync()) {
    stderr.writeln('run from client/ (lib/ not found)');
    exitCode = 1;
    return;
  }

  final refRe = RegExp(r'\bCliTool\b');
  final literalRe = RegExp(r'CliTool\.(' + _agentNames.join('|') + r')\b');
  final collectionRe = RegExp(r'(?:Map|Set|List|Iterable)<CliTool\b');

  var files = 0, refs = 0, literals = 0, collectionTypes = 0;
  final literalsByName = <String, int>{};
  final refsByTopDir = <String, int>{};
  final enumApiCounts = <String, int>{for (final a in _enumApis) a: 0};

  final dartFiles = lib
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));

  for (final f in dartFiles) {
    final s = f.readAsStringSync();
    final n = refRe.allMatches(s).length;
    if (n == 0) continue;
    files++;
    refs += n;

    for (final m in literalRe.allMatches(s)) {
      final name = m.group(1)!;
      literalsByName[name] = (literalsByName[name] ?? 0) + 1;
      literals++;
    }
    for (final api in _enumApis) {
      enumApiCounts[api] =
          enumApiCounts[api]! +
          RegExp('CliTool\\.$api\\b').allMatches(s).length;
    }
    collectionTypes += collectionRe.allMatches(s).length;

    final parts = f.path.split(Platform.pathSeparator);
    // lib/<top>/...
    final top = parts.length > 2 ? parts[1] : '(root)';
    refsByTopDir[top] = (refsByTopDir[top] ?? 0) + n;
  }

  final perCliDirs = <String, int>{};
  final cliDir = Directory('lib/services/cli');
  if (cliDir.existsSync()) {
    for (final e in cliDir.listSync()) {
      if (e is! Directory) continue;
      var c = 0;
      for (final f
          in e
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        c += refRe.allMatches(f.readAsStringSync()).length;
      }
      if (c > 0) {
        perCliDirs[e.path.split(Platform.pathSeparator).last] = c;
      }
    }
  }

  // Path 1 cost (delete the app-side per-CLI implementation, use the agent
  // package): compare how many .dart files each CLI ships app-side against how
  // many its agent package ships. A large app-side number with a tiny agent
  // package means "delete app side" is really "port 300+ files first".
  final agentCoverage = <String, Map<String, int>>{};
  const nonCliDirs = {
    'registry',
    'member_config',
    'session_lifecycle',
    'tasks',
  };
  final cliRoot = Directory('lib/services/cli');
  if (cliRoot.existsSync()) {
    int dartCount(Directory d) => d
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .length;
    for (final e in cliRoot.listSync()) {
      if (e is! Directory) continue;
      final name = e.path.split(Platform.pathSeparator).last;
      if (nonCliDirs.contains(name)) continue;
      final appFiles = dartCount(e);
      if (appFiles == 0) continue;
      final pkgLib = Directory(
        'packages/teampilot-agents/teampilot-agent-$name/lib',
      );
      agentCoverage[name] = {
        'appFiles': appFiles,
        'agentPackageFiles': pkgLib.existsSync() ? dartCount(pkgLib) : 0,
      };
    }
  }

  final report = {
    'totals': {
      'files': files,
      'refs': refs,
      'literals': literals,
      'collectionTypes': collectionTypes,
    },
    'enumApis': enumApiCounts,
    'literalsByName': Map.fromEntries(
      literalsByName.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value)),
    ),
    'refsByTopDir': Map.fromEntries(
      refsByTopDir.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
    ),
    'cliImplementationDirs': Map.fromEntries(
      perCliDirs.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
    ),
    'agentPackageCoverage': Map.fromEntries(
      agentCoverage.entries.toList()
        ..sort((a, b) => b.value['appFiles']!.compareTo(a.value['appFiles']!)),
    ),
    'note':
        'lib-side exhaustive switches are NOT counted here; measure them by '
        'adding a public probe enum value and running `flutter analyze` '
        '(spec §60 measured 0).',
  };
  print(const JsonEncoder.withIndent('  ').convert(report));
}
