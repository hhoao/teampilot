import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AcpCapability,
        CliLaunchArgProvider,
        CliLaunchConstraint,
        HeadlessCapability,
        PackageTuiExecutionCapability,
        TerminalBehaviorCapability;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentCapabilitySource, ProtocolCapability, TransportCapability;

import '../../utils/logging/logger.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../io/filesystem.dart';

final class AgentFilesystemAdapter implements AgentWritableFileSystem {
  AgentFilesystemAdapter(this.filesystem, {FileModeSetter? setFileMode})
    : _setFileMode = setFileMode;

  final Filesystem filesystem;
  final FileModeSetter? _setFileMode;

  @override
  Future<AgentFileStat> stat(String path) async =>
      _AgentFileStat(await filesystem.stat(path));

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await filesystem.readBytes(path);
    if (bytes == null) {
      throw FileSystemException('File does not exist', path);
    }
    return Uint8List.fromList(bytes);
  }

  @override
  Future<String> canonicalPath(String path) async {
    final resolved = await filesystem.resolveSymlink(path);
    if (resolved != null) return resolved;
    final context = filesystem.pathContext;
    var current = context.normalize(context.absolute(path));
    final missing = <String>[];
    while (!(await filesystem.stat(current)).exists) {
      final parent = context.dirname(current);
      if (parent == current) {
        throw FileSystemException('Cannot resolve canonical path', path);
      }
      missing.add(context.basename(current));
      current = parent;
    }
    var canonical = current;
    for (final segment in missing.reversed) {
      canonical = context.joinAll([canonical, segment]);
    }
    return canonical;
  }

  @override
  Future<void> atomicWriteBytes(
    String path,
    List<int> bytes, {
    int? mode,
  }) async {
    final context = filesystem.pathContext;
    await filesystem.ensureDir(context.dirname(path));
    final token = Random.secure().nextInt(1 << 32).toRadixString(16);
    final temporary = context.join(
      context.dirname(path),
      '.${context.basename(path)}.$token.tmp',
    );
    try {
      await filesystem.writeBytes(temporary, bytes);
      if (mode != null) {
        final setFileMode = _setFileMode;
        if (setFileMode == null) {
          throw UnsupportedError('File modes are not supported by this host');
        }
        await setFileMode(temporary, mode);
      }
      await filesystem.rename(temporary, path);
    } finally {
      if ((await filesystem.stat(temporary)).exists) {
        await filesystem.removeRecursive(temporary);
      }
    }
  }

  @override
  Future<void> ensureDir(String path) => filesystem.ensureDir(path);

  @override
  Future<void> remove(String path, {required bool recursive}) async {
    final stat = await filesystem.stat(path);
    if (!stat.exists) return;
    final isLink = await filesystem.readSymlinkTarget(path) != null;
    if (!recursive && stat.isDirectory && !isLink) {
      throw FileSystemException('Path is a directory', path);
    }
    await filesystem.removeRecursive(path);
  }

  @override
  Future<void> rename(String source, String destination) =>
      filesystem.rename(source, destination);

  @override
  Future<bool> createLink({required String target, required String linkPath}) =>
      filesystem.createSymlink(target: target, linkPath: linkPath);

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
    List<String> excludedSegments = const [],
  }) async {
    await filesystem.copyTree(source: source, destination: destination);
    if (excludedSegments.isEmpty) return;
    final entries = await filesystem.listDirRecursive(destination);
    final excluded = entries.where((entry) {
      final parts = filesystem.pathContext.split(entry.name);
      return excludedSegments.any(parts.contains);
    }).toList();
    for (final entry in excluded) {
      await filesystem.removeRecursive(
        filesystem.pathContext.join(destination, entry.name),
      );
    }
  }

  @override
  Future<String?> readLink(String path) => filesystem.readSymlinkTarget(path);
}

final class _AgentFileStat implements AgentFileStat {
  const _AgentFileStat(this._stat);

  final FsStat _stat;

  @override
  bool get exists => _stat.exists;

  @override
  bool get isFile => _stat.isFile;

  @override
  bool get isDirectory => _stat.isDirectory;
}

typedef FileModeSetter = Future<void> Function(String path, int mode);

final class PosixFileModeSetter {
  const PosixFileModeSetter();

  Future<void> call(String path, int mode) async {
    final result = await Process.run('chmod', [mode.toRadixString(8), path]);
    if (result.exitCode != 0) {
      throw FileSystemException('Unable to set file mode', path);
    }
  }
}

final class LocalAgentProcessStarter implements ProcessStarter {
  LocalAgentProcessStarter({
    this.includeParentEnvironment = true,
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      Map<String, String>? environment,
      bool includeParentEnvironment,
    })?
    start,
  }) : _start = start ?? Process.start;

  final bool includeParentEnvironment;
  final Future<Process> Function(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment,
  })
  _start;

  @override
  Future<ProcessIo> start({
    required String executable,
    required List<String> arguments,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    final process = await _start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: includeParentEnvironment,
    );
    var inputClosed = false;
    Future<void>? closeFuture;
    Future<void> closeInput() async {
      if (inputClosed) return;
      inputClosed = true;
      await process.stdin.close();
    }

    return (
      stdout: process.stdout.map((bytes) => Uint8List.fromList(bytes)),
      stderr: process.stderr.map((bytes) => Uint8List.fromList(bytes)),
      exitCode: process.exitCode,
      write: (Uint8List data) {
        if (inputClosed) throw StateError('Process input is closed');
        process.stdin.add(data);
      },
      closeInput: closeInput,
      close: () => closeFuture ??= () async {
        await closeInput();
        process.kill();
        await process.exitCode;
      }(),
    );
  }
}

final class AppAgentRuntimeLogger implements AgentRuntimeLogger {
  const AppAgentRuntimeLogger();

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.w(message, error: error, stackTrace: stackTrace);

  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) =>
      appLogger.e(message, error: error, stackTrace: stackTrace);
}

final class RegistryHostCapabilitySource implements AgentCapabilitySource {
  RegistryHostCapabilitySource(this.registry);

  final AgentCapabilityCatalog registry;

  @override
  bool supports(Type port) => port == AgentCapabilitySource;

  @override
  List<AgentCapability> capabilitiesFor(AgentId id) {
    final definition = registry.tryGet(id);
    if (definition == null) return const [];
    return List<AgentCapability>.unmodifiable(
      definition.capabilities.where(
        (capability) =>
            capability is! ProtocolCapability &&
            capability is! TransportCapability &&
            capability is! AcpCapability &&
            capability is! HeadlessCapability &&
            capability is! TerminalBehaviorCapability &&
            capability is! PackageTuiExecutionCapability &&
            capability is! CliLaunchArgProvider &&
            capability is! CliLaunchConstraint,
      ),
    );
  }
}
