import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/storage_maintenance/storage_tool_specs.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Durable segments a disposable path must never name (or contain as a
/// prefix). These hold conversation stores, required package files or auth.
const _forbiddenDurableSegments = <String>[
  'projects',
  'sessions',
  'settings',
  'settings.json',
  'auth.json',
  'package.json',
  'package-lock.json',
  'home/.cursor/chats',
];

/// File suffixes that indicate durable state (databases), never regenerable
/// output.
const _forbiddenSuffixes = <String>['.db', '.sqlite', '-wal', '-shm'];

bool _namesForbiddenDurableState(String path) {
  for (final segment in _forbiddenDurableSegments) {
    if (path == segment || path.startsWith('$segment/')) return true;
  }
  return _forbiddenSuffixes.any(path.endsWith);
}

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  final catalog = AgentCatalog.instance;

  SessionCleanupCapability? cleanupOf(String id) =>
      catalog.capability<SessionCleanupCapability>(AgentId(id));

  CacheLayoutCapability? cacheOf(String id) =>
      catalog.capability<CacheLayoutCapability>(AgentId(id));

  test('catalog covers every built-in agent id', () {
    expect(catalog.all.length, builtInAgentIds.length);
    for (final id in builtInAgentIds) {
      expect(catalog.tryGet(id), isNotNull, reason: id.value);
    }
  });

  test('only the declared CLIs register a cleanup capability', () {
    const expected = {
      'antigravity',
      'claude',
      'codebuddy',
      'codex',
      'cursor',
      'grok',
      'qoder',
      'qoder-cn',
    };
    final registered = <String>{
      for (final id in builtInAgentIds)
        if (cleanupOf(id.value) != null) id.value,
    };
    expect(registered, expected);
  });

  test('declared disposable paths are well formed and never durable', () {
    for (final id in builtInAgentIds) {
      final cleanup = cleanupOf(id.value);
      if (cleanup == null) continue;
      final declared = <String>[
        ...cleanup.disposableLogPaths,
        ...cleanup.disposableCachePaths,
        ...cleanup.protectedRuntimePaths,
      ];
      for (final path in declared) {
        final reason = '${id.value}: "$path"';
        expect(path, isNotEmpty, reason: reason);
        expect(path.startsWith('/'), isFalse, reason: reason);
        expect(path.contains('..'), isFalse, reason: reason);
        expect(path.endsWith('/'), isFalse, reason: reason);
        expect(
          _namesForbiddenDurableState(path),
          isFalse,
          reason: '$reason names durable state',
        );
      }
    }
  });

  test('declared cache paths reuse the agent-owned cache bindings', () {
    for (final id in builtInAgentIds) {
      final cleanup = cleanupOf(id.value);
      final cache = cacheOf(id.value);
      if (cleanup == null || cache == null) continue;
      // Agents without cache bindings cannot reuse a toolRel; their declared
      // paths are still covered by the forbidden-segment checks above.
      if (cache.bindings.isEmpty) continue;
      final toolRels = cache.bindings.map((binding) => binding.toolRel).toSet();
      for (final path in cleanup.disposableCachePaths) {
        expect(
          toolRels,
          contains(path),
          reason: '${id.value} declares an invented cache path "$path"',
        );
      }
    }
  });

  test('each declared CLI keeps its expected paths', () {
    final codebuddy = cleanupOf('codebuddy')!;
    expect(
      codebuddy.disposableLogPaths,
      containsAll(<String>['logs', 'traces', 'file-history']),
    );

    final codex = cleanupOf('codex')!;
    expect(codex.disposableCachePaths, contains('.tmp/plugins'));

    final opencode = cleanupOf('opencode');
    expect(opencode?.disposableCachePaths ?? const <String>[], isEmpty);
  });

  test('spec map exposes the declared paths used by the storage page', () {
    final specs = storageSpecsFor(AgentCatalog.instance);
    expect(
      specs['codebuddy']!.logPaths,
      containsAll(<String>['logs', 'traces', 'file-history']),
    );
    expect(specs['codex']!.cachePaths, contains('.tmp/plugins'));
    expect(specs['cursor']!.cachePaths, contains('home/.cursor/plugins/cache'));
    expect(specs['antigravity']!.cachePaths, ['home/.npm']);
    expect(specs['opencode']!.cachePaths, isEmpty);
    expect(specs['doubao']!.logPaths, isEmpty);
  });
}
