import 'package:teampilot_common/teampilot_common.dart';

abstract interface class AgentStorage {
  String homeDirectory();
  Map<String, Object?>? readJson(String path);
  void writeJson(String path, Map<String, Object?> value);
}

/// Host filesystem surface an agent package needs. Signatures mirror the
/// real `Filesystem` calls in claude's roster activity source (Spec 1/1B-4).
abstract interface class AgentFileSystem {
  /// Equivalent of `Filesystem.pathContext.joinAll(parts)`.
  String joinAll(Iterable<String> parts);

  /// Projection of `Filesystem.stat(path)`: existence + modification time.
  Future<AgentFileStat> stat(String path);

  /// Equivalent of `Filesystem.readString(path)`.
  Future<String?> readString(String path);
}

/// Pure-Dart projection of `FsStat` for use inside agent packages.
final class AgentFileStat {
  const AgentFileStat({required this.exists, this.mtime});

  final bool exists;
  final DateTime? mtime;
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

abstract interface class AgentLogger {
  void info(String message);
  void warning(String message);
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
