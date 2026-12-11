import 'storage_usage_models.dart';

/// Maps a session-relative path to a cleanup category.
///
/// The runtime tree has three shapes — `runtime/{tool}/`,
/// `runtime/{memberId}/{tool}/` and `runtime/_shared/{tool}/` — so a match is
/// `runtime/` plus **at most three** leading segments plus a whitelisted
/// suffix. The depth cap is what keeps `runtime/codex/skills/<name>/logs` (a
/// skill's own asset directory) out of the match set.
class StoragePathRules {
  const StoragePathRules();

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
    for (var depth = 1; depth <= 3; depth++) {
      final match = _matchAt(parts, depth);
      if (match != null) return match;
    }
    return null;
  }

  StorageCategory? _matchAt(List<String> parts, int at) {
    if (parts.length <= at) return null;
    final name = parts[at];
    if (_logNames.contains(name)) return StorageCategory.runtimeLogs;
    if (_cacheNames.contains(name)) return StorageCategory.cliCaches;
    if (name == 'plugins' &&
        parts.length > at + 1 &&
        parts[at + 1] == 'cache') {
      return StorageCategory.cliCaches;
    }
    if (name.endsWith('.log') ||
        name.endsWith('-wal') ||
        name.endsWith('-shm')) {
      return StorageCategory.runtimeLogs;
    }
    return null;
  }
}
