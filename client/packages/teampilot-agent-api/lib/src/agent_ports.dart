import 'package:path/path.dart' as p;
import 'package:teampilot_common/teampilot_common.dart';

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
  void info(String message, {Object? error, StackTrace? stackTrace});
  void warning(String message, {Object? error, StackTrace? stackTrace});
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
  });

  final AgentStorage? storage;
  final AgentFileSystem? fileSystem;
  final AgentProcessRunner? processRunner;
  final AgentModelCatalog? modelCatalog;
  final AgentAcpRuntime? acpRuntime;
  final AgentHookRuntime? hookRuntime;
  final AgentLocalization? localization;
  final AgentLogger? logger;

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
