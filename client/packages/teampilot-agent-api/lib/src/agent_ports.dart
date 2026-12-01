import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// The filesystem port family is declared once, in the contract package, and
/// re-exported here so agent packages keep importing a single entry point.
///
/// Declaring a second `AgentFileSystem` / `AgentWritableFileSystem` in this
/// package is what forced two adapters (and two atomic-write orders) between
/// the host filesystem and the plan interpreter. The contract declaration is
/// the lower layer and both sides speak it, so there is nothing left to
/// translate.
export 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show
        AgentBytesAtomicWriter,
        AgentDirEntry,
        AgentFileStat,
        AgentFileSystem,
        AgentFileSystemPaths,
        AgentFileSystemPlanOps,
        AgentWritableFileSystem,
        PathAddressing;

abstract interface class AgentStorage {
  String homeDirectory();
  Map<String, Object?>? readJson(String path);
  void writeJson(String path, Map<String, Object?> value);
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

/// Logger that drops everything; used when no host logger was injected.
final class NoopAgentLogger implements AgentLogger {
  const NoopAgentLogger();

  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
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
Future<AgentFileStat> agentLstat(AgentFileSystem fs, String path) async {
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
