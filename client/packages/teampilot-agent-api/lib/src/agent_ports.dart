import 'package:path/path.dart' as p;
import 'package:teampilot_common/teampilot_common.dart';

import 'models/app_provider_config.dart';

abstract interface class AgentStorage {
  String homeDirectory();
  Map<String, Object?>? readJson(String path);
  void writeJson(String path, Map<String, Object?> value);
}

/// Host filesystem surface shared agent code needs.
///
/// Declared from the real call sites in the history locator / cache-token
/// engine (Spec 1/1B-6). The app's `Filesystem` implements this interface
/// directly, so a host filesystem instance *is* the port implementation and no
/// adapter or per-call copying is needed.
abstract interface class AgentFileSystem {
  /// `Filesystem.pathContext`: local POSIX or Windows path semantics.
  p.Context get pathContext;

  Future<AgentFileStat> stat(String path);

  Future<String?> readString(String path);

  Future<List<int>?> readBytes(String path);

  /// Up to [length] bytes from [offset]. Null if missing. Shorter at EOF.
  Future<List<int>?> readBytesRange(String path, int offset, int length);

  Future<List<AgentDirEntry>> listDir(String path);

  /// Recursive listing (the port's only consumer is the history page reader).
  Future<List<AgentDirEntry>> listDirRecursive(String path);

  /// Creates [path] and any missing parents (no-op when it already exists).
  Future<void> ensureDir(String path);

  /// Writes [content] atomically: the target is replaced only after the full
  /// write succeeds, so a crash cannot leave a half-written config behind.
  Future<void> atomicWrite(String path, String content);

  /// Deletes [path] and everything under it (no-op when absent).
  Future<void> removeRecursive(String path);
}

/// File-system operations that write, link or copy.
///
/// [AgentFileSystem] is the read surface every capability can rely on; this
/// wider port adds the operations that config writers and cache mirrors need.
/// The host `Filesystem` implements it directly, so a host instance is still
/// the port implementation — a read-only fake keeps implementing only
/// [AgentFileSystem] and fails loudly where it cannot write.
abstract interface class AgentWritableFileSystem implements AgentFileSystem {
  /// Whether writes cross a network/exec hop instead of the local disk.
  bool get isRemote;

  Future<void> rename(String from, String to);

  Future<void> writeString(String path, String content);

  Future<void> writeBytes(String path, List<int> bytes);

  Future<void> appendBytes(String path, List<int> bytes);

  Future<void> appendString(String path, String content);

  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  });

  /// Resolved target path when [linkPath] is a symlink; otherwise `null`.
  Future<String?> readSymlinkTarget(String linkPath);

  /// Canonical absolute path of [path] with all symlinks resolved, or `null`.
  Future<String?> resolveSymlink(String path);

  Future<void> copyTree({required String source, required String destination});

  Future<void> copyFile(String source, String destination);

  Future<String> createTempDir({String? prefix, String? parent});
}

/// Stat surface that can tell a symlink from its target.
///
/// Optional: the host `FsStat` implements it; a minimal fake need not, and
/// callers fall back to plain [AgentFileSystem.stat].
abstract interface class AgentSymlinkStat implements AgentFileStat {
  bool get isSymlink;
}

/// FS that can stat without following a final symlink.
abstract interface class AgentSymlinkFileSystem {
  Future<AgentFileStat> lstat(String path);
}

/// Read-only projection of a host stat result.
///
/// Implemented by the host's own stat type (`FsStat`), so reading a stat never
/// allocates or copies fields.
abstract interface class AgentFileStat {
  bool get exists;
  bool get isFile;
  bool get isDirectory;
  int? get size;
  DateTime? get mtime;
}

/// Read-only projection of a host directory entry.
///
/// Implemented by the host's own entry type (`FsDirEntry`).
abstract interface class AgentDirEntry {
  String get name;
  bool get isDirectory;
}

abstract interface class AgentProcessRunner {
  ({int exitCode, String stdout, String stderr}) run(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  });
}

abstract interface class AgentModelCatalog {
  List<Map<String, Object?>> providers(AgentId id);
}

abstract interface class AgentAcpRuntime {
  String? locateAdapter(AgentId id);
}

abstract interface class AgentHookRuntime {
  String renderGlueScript(String hookId, String event, String command);
}

abstract interface class AgentLocalization {
  String label(String key);
}

/// Host logging surface an agent package needs.
///
/// Shapes mirror the app's `AppLogger.i` / `AppLogger.w` call sites that the
/// moved claude-family history engines use (`compatible_side_resolver.dart`,
/// `compatible_tool_result_enricher.dart`), so diagnostics survive the move.
abstract interface class AgentLogger {
  void debug(String message, {Object? error, StackTrace? stackTrace});

  void info(String message, {Object? error, StackTrace? stackTrace});
  void warning(String message, {Object? error, StackTrace? stackTrace});
}

/// Path fields a moved CLI implementation may read.
///
/// Kept one field wide today: packages only need the app-data root to place
/// provider/config artifacts. Add a field here (and implement it on the app's
/// `AppPaths`) rather than widening [AgentHomeStorage] with app-only helpers.
abstract interface class AgentAppPaths {
  /// TeamPilot app-data root.
  String get basePath;
}

/// Host home plane a moved CLI implementation may touch.
///
/// Deliberately narrow: the app's `HomeStorage` implements it, but packages only
/// get paths + a filesystem, never the control plane (SSH clients, swaps).
abstract interface class AgentHomeStorage {
  /// TeamPilot app-data root (`AppPaths.basePath`).
  String get rootPath;

  /// Path layout over [rootPath] (the app's `AppPaths`).
  AgentAppPaths get paths;

  /// Per-CLI runtime filesystem (local disk or remote work plane).
  AgentWritableFileSystem get fs;

  /// User home on the machine the CLI runs on.
  String get home;

  /// Whether path joins on this plane use POSIX separators.
  bool get usesPosixPaths;
}

/// Read side of the provider catalog (`AppProviderRepository`).
///
/// Provider implementations resolve the member/team/default provider through
/// this port instead of reaching into the app repository.
abstract interface class AppProviderCatalog {
  Future<List<AppProviderConfig>> loadProviders(AgentId cli);

  Future<AppProviderConfig?> findById(AgentId cli, String providerId);

  Future<void> saveProviders(AgentId cli, List<AppProviderConfig> providers);
}

/// Host-installed factory for the provider catalog.
///
/// Packages cannot construct the app repository, but headless provisioning that
/// only received home storage still needs a catalog. The host installs a factory
/// (`AppAgentPorts.build`, test harness) so the fallback works without threading
/// a second object through every constructor.
abstract final class AgentProviderCatalogHost {
  AgentProviderCatalogHost._();

  static AppProviderCatalog Function(AgentHomeStorage storage)? factory;

  /// Builds a catalog over the launch control-plane base path while sharing
  /// the host's storage (credential lookup). Packages use this when the launch
  /// context's catalog paths differ from the bootstrap home.
  static AppProviderCatalog Function({
    required AgentHomeStorage storage,
    required String basePath,
    required AgentWritableFileSystem fs,
  })?
  launchFactory;

  static AppProviderCatalog of(AgentHomeStorage storage) {
    final f = factory;
    if (f == null) {
      throw StateError(
        'No AppProviderCatalog factory installed; pass providerCatalog or run '
        'through AppAgentPorts.build.',
      );
    }
    return f(storage);
  }

  static AppProviderCatalog forLaunch({
    required AgentHomeStorage storage,
    required String basePath,
    required AgentWritableFileSystem fs,
  }) {
    final f = launchFactory;
    if (f == null) {
      throw StateError(
        'No launch AppProviderCatalog factory installed; pass providerCatalog '
        'or run through AppAgentPorts.build.',
      );
    }
    return f(storage: storage, basePath: basePath, fs: fs);
  }
}

/// Host-side ports injected into every agent definition.
final class AgentPorts {
  const AgentPorts({
    this.storage,
    this.fileSystem,
    this.processRunner,
    this.modelCatalog,
    this.acpRuntime,
    this.hookRuntime,
    this.localization,
    this.logger,
    this.homeStorage,
    this.providerCatalog,
  });

  final AgentStorage? storage;
  final AgentFileSystem? fileSystem;
  final AgentProcessRunner? processRunner;
  final AgentModelCatalog? modelCatalog;
  final AgentAcpRuntime? acpRuntime;
  final AgentHookRuntime? hookRuntime;
  final AgentLocalization? localization;
  final AgentLogger? logger;
  final AgentHomeStorage? homeStorage;
  final AppProviderCatalog? providerCatalog;

  List<String> missing() => [
    if (storage == null) 'storage',
    if (fileSystem == null) 'fileSystem',
    if (processRunner == null) 'processRunner',
    if (modelCatalog == null) 'modelCatalog',
    if (acpRuntime == null) 'acpRuntime',
    if (hookRuntime == null) 'hookRuntime',
    if (localization == null) 'localization',
    if (logger == null) 'logger',
  ];
}

/// `lstat` when the backend supports it, otherwise `stat`.
///
/// Minimal test fakes implement neither the symlink ports nor lstat, so callers
/// degrade instead of forcing every fake to grow a method.
/// Host-installed lstat bridge.
Future<AgentFileStat> Function(AgentFileSystem fs, String path)? agentLstatHook;

Future<AgentFileStat> agentLstat(AgentFileSystem fs, String path) async {
  final hook = agentLstatHook;
  if (hook != null) {
    try {
      return await hook(fs, path);
    } on Object {
      // Fall through to the portable paths.
    }
  }
  if (fs is AgentSymlinkFileSystem) {
    return (fs as AgentSymlinkFileSystem).lstat(path);
  }
  try {
    final dynamic backend = fs;
    final result = await backend.lstat(path);
    if (result is AgentFileStat) return result;
  } on Object {
    // Backend has no lstat; fall through to stat.
  }
  return fs.stat(path);
}
