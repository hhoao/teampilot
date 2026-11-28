import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

/// Applies a capability-produced config plan to one target filesystem.
///
/// Capabilities describe target writes; this host-side interpreter owns the
/// sandbox, path resolution and the concrete writes. Applying through the
/// caller's own [fs] keeps launch staging faithful: a manifest filesystem
/// records the operations exactly as it recorded the former direct writes.
final class ConfigPlanApplier {
  ConfigPlanApplier(this.fs);

  final AgentWritableFileSystem fs;

  /// [AgentConfigPlanExecutor] backed by the host interpreter.
  static Future<contracts.ApplyResult> execute(
    AgentWritableFileSystem fs,
    contracts.ApplyPlan plan,
  ) => ConfigPlanApplier(fs).apply(plan);

  Future<contracts.ApplyResult> apply(contracts.ApplyPlan plan) async {
    if (plan.operations.isEmpty) {
      return contracts.ApplyResult(status: contracts.ApplyStatus.completed);
    }
    // ApplyPathSandbox requires an existing workRoot; the config/tool dir a
    // capability targets is owned by this step.
    await fs.ensureDir(plan.workRoot);
    final interpreter = PlanInterpreter(
      fileSystem: _PlanFileSystem(fs),
      codec: const contracts.DartConfigFormatCodec(),
      stepRunner: const _RejectingArtifactSteps(),
    );
    return interpreter.apply(plan);
  }
}

/// Whether applying [plan] writes file content (as opposed to only removing
/// stale targets or declaring environment).
bool planWritesContent(contracts.ApplyPlan plan) => plan.operations.any(
  (operation) =>
      operation is contracts.WriteJson ||
      operation is contracts.MergeJson ||
      operation is contracts.WriteToml ||
      operation is contracts.MergeToml ||
      operation is contracts.WriteText ||
      operation is contracts.WriteBytes ||
      operation is contracts.WriteScript,
);

final class _PlanFileSystem implements contracts.AgentWritableFileSystem {
  _PlanFileSystem(this._fs);

  final AgentWritableFileSystem _fs;

  @override
  Future<contracts.AgentFileStat> stat(String path) async =>
      _PlanFileStat(await _fs.stat(path));

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await _fs.readBytes(path);
    if (bytes == null) {
      throw FileSystemException('File does not exist', path);
    }
    return Uint8List.fromList(bytes);
  }

  @override
  Future<String> canonicalPath(String path) async {
    final resolved = await _fs.resolveSymlink(path);
    if (resolved != null) return resolved;
    final context = _fs.pathContext;
    var current = context.normalize(context.absolute(path));
    final missing = <String>[];
    while (!(await _fs.stat(current)).exists) {
      final parent = context.dirname(current);
      if (parent == current) {
        throw FileSystemException('Cannot resolve canonical path', path);
      }
      missing.add(context.basename(current));
      current = parent;
    }
    var canonical = current;
    for (final segment in missing.reversed) {
      canonical = context.join(canonical, segment);
    }
    return canonical;
  }

  @override
  Future<void> atomicWriteBytes(
    String path,
    List<int> bytes, {
    int? mode,
  }) async {
    if (mode != null) {
      throw UnsupportedError('Config plans with file modes are not supported');
    }
    // Route through the host's string atomic write: staging manifests record
    // one write, matching the former capability-level writes.
    await _fs.atomicWrite(path, utf8.decode(bytes));
  }

  @override
  Future<void> ensureDir(String path) => _fs.ensureDir(path);

  @override
  Future<void> remove(String path, {required bool recursive}) async {
    final stat = await _fs.stat(path);
    if (!stat.exists) return;
    final isLink = await _fs.readSymlinkTarget(path) != null;
    if (!recursive && stat.isDirectory && !isLink) {
      throw FileSystemException('Path is a directory', path);
    }
    await _fs.removeRecursive(path);
  }

  @override
  Future<void> rename(String source, String destination) =>
      _fs.rename(source, destination);

  @override
  Future<bool> createLink({required String target, required String linkPath}) =>
      _fs.createSymlink(target: target, linkPath: linkPath);

  @override
  Future<void> copyTree({
    required String source,
    required String destination,
    List<String> excludedSegments = const [],
  }) async {
    await _fs.copyTree(source: source, destination: destination);
    if (excludedSegments.isEmpty) return;
    final entries = await _fs.listDirRecursive(destination);
    for (final entry in entries) {
      if (excludedSegments.any(_fs.pathContext.split(entry.name).contains)) {
        await _fs.removeRecursive(
          _fs.pathContext.join(destination, entry.name),
        );
      }
    }
  }

  @override
  Future<String?> readLink(String path) => _fs.readSymlinkTarget(path);
}

final class _PlanFileStat implements contracts.AgentFileStat {
  const _PlanFileStat(this._stat);

  final AgentFileStat _stat;

  @override
  bool get exists => _stat.exists;

  @override
  bool get isFile => _stat.isFile;

  @override
  bool get isDirectory => _stat.isDirectory;
}

final class _RejectingArtifactSteps implements contracts.ArtifactStepRunner {
  const _RejectingArtifactSteps();

  @override
  Future<void> run({
    required String stepId,
    required String idempotencyKey,
    required Map<String, String> arguments,
    required Map<String, String> environment,
  }) async {
    throw UnsupportedError('Config plans do not run artifact steps: $stepId');
  }
}
