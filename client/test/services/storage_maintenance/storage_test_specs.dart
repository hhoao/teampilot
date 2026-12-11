import 'package:teampilot/services/storage_maintenance/storage_path_rules.dart';

/// Per-tool specs that mirror the on-disk fixtures used by the storage tests.
///
/// They stand in for the declarations the individual agent packages will make
/// (a later task); the storage services only need the resulting map.
const Map<String, ToolStorageSpec> testStorageSpecs = {
  'codex': ToolStorageSpec(
    logPaths: ['logs', 'traces', 'file-history'],
    cachePaths: [
      'cache',
      'tmp',
      '.tmp',
      '.tmp/plugins',
      'plugins/cache',
      'node_modules',
    ],
  ),
  'opencode': ToolStorageSpec(cachePaths: ['cache', 'tmp', 'node_modules']),
  'cursor': ToolStorageSpec(logPaths: ['logs'], cachePaths: ['cache']),
  'qoder-cn': ToolStorageSpec(logPaths: ['logs'], cachePaths: ['cache']),
  'claude': ToolStorageSpec(
    logPaths: ['logs', 'traces', 'file-history'],
    cachePaths: ['cache'],
  ),
  'codebuddy': ToolStorageSpec(
    logPaths: ['logs', 'traces', 'file-history'],
    cachePaths: ['cache'],
  ),
};

/// Rules backed by [testStorageSpecs].
const StoragePathRules testStorageRules = StoragePathRules(
  tools: testStorageSpecs,
);
