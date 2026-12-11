import 'storage_usage_models.dart';

/// Disposable and protected paths that one CLI declares for its session
/// runtime directory.
///
/// All paths are relative to `<session>/runtime/<toolId>/`. A path matches
/// itself and every descendant.
final class ToolStorageSpec {
  const ToolStorageSpec({
    this.logPaths = const [],
    this.cachePaths = const [],
    this.protectedPaths = const [],
  });

  final List<String> logPaths;
  final List<String> cachePaths;
  final List<String> protectedPaths;
}

/// Maps a session-relative path to a cleanup category using the per-tool spec
/// declared by each CLI.
///
/// A path is classified only when `runtime/<tool>/…` names a tool present in
/// [tools]; an unknown CLI is never cleaned. For a known tool the relative
/// path below the tool directory is matched against the spec: protected paths
/// win, then cache paths, then log paths, and finally any `.log` file.
class StoragePathRules {
  const StoragePathRules({required this.tools});

  final Map<String, ToolStorageSpec> tools;

  StorageCategory? classify(String relativePath) {
    final parts = relativePath.replaceAll('\\', '/').split('/');
    if (parts.length < 3 || parts.first != 'runtime') return null;
    final spec = tools[parts[1]];
    if (spec == null) return null;
    final relative = parts.sublist(2).join('/');
    if (_matchesAny(relative, spec.protectedPaths)) return null;
    if (_matchesAny(relative, spec.cachePaths)) {
      return StorageCategory.cliCaches;
    }
    if (_matchesAny(relative, spec.logPaths)) {
      return StorageCategory.runtimeLogs;
    }
    if (parts.last.endsWith('.log')) return StorageCategory.runtimeLogs;
    return null;
  }

  static bool _matchesAny(String relative, List<String> paths) =>
      paths.any((path) => relative == path || relative.startsWith('$path/'));
}
