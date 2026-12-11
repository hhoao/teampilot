import 'package:teampilot_agents_bundle/register_all.g.dart'
    show builtInAgentIds;

import 'storage_usage_models.dart';

/// Every built-in CLI tool id, the set a path segment must belong to before a
/// whitelisted suffix is treated as disposable CLI state.
final Set<String> _builtInToolIds = {
  for (final id in builtInAgentIds) id.value,
};

/// Maps a session-relative path to a cleanup category.
///
/// The runtime tree has three shapes — `runtime/{tool}/`,
/// `runtime/{memberId}/{tool}/` and `runtime/_shared/{tool}/` — so a match is
/// `runtime/` plus a known CLI tool id plus a whitelisted suffix. Gating on the
/// tool id keeps `runtime/codex/skills/<name>/logs` (a skill's own asset
/// directory) and a tool-level `projects/cache` or `sessions/tmp` out of the
/// match set even when their suffix collides with the whitelist.
class StoragePathRules {
  StoragePathRules({Set<String>? toolIds})
    : toolIds = toolIds ?? _builtInToolIds;

  final Set<String> toolIds;

  static const Set<String> _logNames = {'logs', 'traces', 'file-history'};
  static const Set<String> _cacheNames = {
    'cache',
    'tmp',
    '.tmp',
    'node_modules',
  };

  StorageCategory? classify(String relativePath) {
    final parts = relativePath.replaceAll('\\', '/').split('/');
    if (parts.length < 3 || parts.first != 'runtime') return null;
    for (var toolIndex = 1; toolIndex <= 3; toolIndex++) {
      if (toolIndex >= parts.length) break;
      if (!toolIds.contains(parts[toolIndex])) continue;
      final suffixIndex = toolIndex + 1;
      if (suffixIndex >= parts.length) continue;
      final match = _classifySuffix(parts, suffixIndex);
      if (match != null) return match;
    }
    return null;
  }

  StorageCategory? _classifySuffix(List<String> parts, int at) {
    final name = parts[at];
    if (_logNames.contains(name)) return StorageCategory.runtimeLogs;
    if (_cacheNames.contains(name)) return StorageCategory.cliCaches;
    if (name == 'plugins' &&
        at + 1 < parts.length &&
        parts[at + 1] == 'cache') {
      return StorageCategory.cliCaches;
    }
    if (name.endsWith('.log')) return StorageCategory.runtimeLogs;
    return null;
  }
}
