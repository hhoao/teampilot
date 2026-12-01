import 'package:crypto/crypto.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'apply_path_sandbox.dart';

final class PlanInterpreter {
  PlanInterpreter({
    required this.fileSystem,
    required this.codec,
    required this.stepRunner,
  });

  final AgentWritableFileSystem fileSystem;
  final StandardConfigFormatCodec codec;
  final ArtifactStepRunner stepRunner;

  Future<void> validate(ApplyPlan plan) =>
      ApplyPathSandbox(fileSystem: fileSystem, plan: plan).validatePlan();

  Future<void> checkPreconditions(ApplyPlan plan) async {
    final sandbox = ApplyPathSandbox(fileSystem: fileSystem, plan: plan);
    await sandbox.initialize();
    for (final precondition in plan.preconditions) {
      final path = await sandbox.resolve(precondition.path);
      final stat = await fileSystem.stat(path.canonical);
      switch (precondition) {
        case PathExists():
          if (!stat.exists) {
            throw PlanApplyException(
              'Required path is missing: ${precondition.path}',
              code: 'precondition_failed',
            );
          }
        case PathAbsent():
          if (stat.exists) {
            throw PlanApplyException(
              'Path must be absent: ${precondition.path}',
              code: 'precondition_failed',
            );
          }
        case PathIsFile(:final sha256):
          if (!stat.exists || !stat.isFile) {
            throw PlanApplyException(
              'Path is not a file: ${precondition.path}',
              code: 'precondition_failed',
            );
          }
          if (sha256 != null && await _digestOf(path) != sha256) {
            throw PlanApplyException(
              'File digest mismatch: ${precondition.path}',
              code: 'precondition_failed',
            );
          }
        case PathIsDirectory():
          if (!stat.exists || !stat.isDirectory) {
            throw PlanApplyException(
              'Path is not a directory: ${precondition.path}',
              code: 'precondition_failed',
            );
          }
      }
    }
  }

  Future<ApplyResult> apply(ApplyPlan plan) async {
    await validate(plan);
    await checkPreconditions(plan);
    final blobs = {for (final blob in plan.blobs) blob.digest: blob};
    final applied = <AppliedOperation>[];
    final environment = <String, String>{};
    for (final operation in plan.operations) {
      applied.add(
        await execute(plan, operation, blobs: blobs, environment: environment),
      );
    }
    return ApplyResult(
      status: ApplyStatus.completed,
      applied: applied,
      environment: environment,
    );
  }

  /// Bytes of [path]; a plan precondition or operation that names a file is
  /// allowed to find it missing (the caller decides what that means).
  Future<List<int>?> _bytes(RootedPath path) =>
      fileSystem.readBytes(path.canonical);

  Future<List<int>> _requireBytes(RootedPath path) async {
    final bytes = await _bytes(path);
    if (bytes == null) {
      throw PlanApplyException(
        'Source file is missing: ${path.canonical}',
        code: 'missing_file',
      );
    }
    return bytes;
  }

  /// Hex digest of [path], or `null` when the file is gone.
  ///
  /// Journal verification compares against this instead of asserting the file
  /// exists, so a deleted file reads as drift rather than a crash.
  Future<String?> _digestOf(RootedPath path) async {
    final bytes = await _bytes(path);
    return bytes == null ? null : contentSha256Hex(bytes);
  }

  Future<AppliedOperation> execute(
    ApplyPlan plan,
    ConfigOperation operation, {
    required Map<String, PlanBlob> blobs,
    required Map<String, String> environment,
  }) async {
    final sandbox = ApplyPathSandbox(fileSystem: fileSystem, plan: plan);
    try {
      return await _execute(operation, sandbox, blobs, environment);
    } on PlanApplyException {
      rethrow;
    } on Object catch (error) {
      throw PlanApplyException(
        'Operation ${operation.id} failed: $error',
        code: 'operation_failed',
      );
    }
  }

  Future<AppliedOperation> _execute(
    ConfigOperation operation,
    ApplyPathSandbox sandbox,
    Map<String, PlanBlob> blobs,
    Map<String, String> environment,
  ) async {
    switch (operation) {
      case WriteJson(:final path, :final blobDigest, :final mode):
        final bytes = codec.encodeJson(
          codec.decodeJson(_blob(blobs, blobDigest).bytes),
        );
        return _write(operation.id, path, bytes, mode, sandbox);
      case MergeJson(:final path, :final blobDigest, :final mode):
        final patch = codec.decodeJson(_blob(blobs, blobDigest).bytes);
        final base = await _readJson(await sandbox.resolve(path));
        return _write(
          operation.id,
          path,
          codec.encodeJson(codec.mergeJson(base, patch)),
          mode,
          sandbox,
        );
      case WriteToml(:final path, :final blobDigest, :final mode):
        final bytes = codec.encodeToml(
          codec.decodeToml(_blob(blobs, blobDigest).bytes),
        );
        return _write(operation.id, path, bytes, mode, sandbox);
      case MergeToml(:final path, :final blobDigest, :final mode):
        final patch = codec.decodeToml(_blob(blobs, blobDigest).bytes);
        final base = await _readToml(await sandbox.resolve(path));
        return _write(
          operation.id,
          path,
          codec.encodeToml(codec.mergeToml(base, patch)),
          mode,
          sandbox,
        );
      case WriteText(:final path, :final blobDigest, :final mode):
        return _write(
          operation.id,
          path,
          _blob(blobs, blobDigest).bytes,
          mode,
          sandbox,
        );
      case WriteBytes(:final path, :final blobDigest, :final mode):
        return _write(
          operation.id,
          path,
          _blob(blobs, blobDigest).bytes,
          mode,
          sandbox,
        );
      case WriteScript(:final path, :final blobDigest):
        return _write(
          operation.id,
          path,
          _blob(blobs, blobDigest).bytes,
          0x1A4,
          sandbox,
        );
      case LinkDirectory(:final path, :final target):
        final resolved = await sandbox.resolveNode(path);
        final resolvedTarget = await sandbox.resolve(target);
        if (!(await fileSystem.stat(resolvedTarget.canonical)).isDirectory) {
          throw PlanApplyException(
            'Link target is not a directory: $target',
            code: 'invalid_link_target',
          );
        }
        await fileSystem.ensureDir((await sandbox.parent(path)).canonical);
        final linkTarget = await sandbox.linkTarget(path, target);
        await fileSystem.removePath(resolved.canonical, recursive: true);
        final linked = await fileSystem.createSymlink(
          target: linkTarget,
          linkPath: resolved.canonical,
        );
        if (!linked) {
          throw PlanApplyException(
            'Link creation is not supported: $path',
            code: 'invalid_link_target',
          );
        }
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case MaterializeDirectory(:final path, :final source):
        final resolved = await sandbox.resolveNode(path);
        final sourceStat = await fileSystem.stat(source.canonical);
        if (!sourceStat.isDirectory) {
          throw PlanApplyException(
            'Materialize source is not a directory: ${source.canonical}',
            code: 'invalid_link_target',
          );
        }
        await fileSystem.ensureDir((await sandbox.parent(path)).canonical);
        await fileSystem.removePath(resolved.canonical, recursive: true);
        final linked = await fileSystem.createSymlink(
          target: source.canonical,
          linkPath: resolved.canonical,
        );
        if (!linked) {
          await fileSystem.copyTree(
            source: source.canonical,
            destination: resolved.canonical,
          );
        }
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case EnsureDirectory(:final path):
        await fileSystem.ensureDir((await sandbox.resolveNode(path)).canonical);
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case RenamePath(:final from, :final to):
        final source = await sandbox.resolveNode(from);
        final destination = await sandbox.resolveNode(to);
        await fileSystem.ensureDir((await sandbox.parent(to)).canonical);
        await fileSystem.rename(source.canonical, destination.canonical);
        return AppliedOperation(operationId: operation.id, path: to.canonical);
      case SymlinkPath(:final path, :final target):
        final resolved = await sandbox.resolveNode(path);
        await fileSystem.ensureDir((await sandbox.parent(path)).canonical);
        await fileSystem.removePath(resolved.canonical, recursive: true);
        if (!await fileSystem.createSymlink(
          target: target.canonical,
          linkPath: resolved.canonical,
        )) {
          throw PlanApplyException(
            'Link creation is not supported: $path',
            code: 'invalid_link_target',
          );
        }
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case CopyFile(:final source, :final path, :final mode):
        return _write(
          operation.id,
          path,
          await _requireBytes(source),
          mode,
          sandbox,
        );
      case CopyDirectory(:final source, :final path, :final excludedSegments):
        final resolved = await sandbox.resolveNode(path);
        await fileSystem.ensureDir((await sandbox.parent(path)).canonical);
        await fileSystem.removePath(resolved.canonical, recursive: true);
        await fileSystem.copyTreeExcluding(
          source: source.canonical,
          destination: resolved.canonical,
          excludedSegments: excludedSegments,
        );
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case RemovePath(:final path, :final recursive):
        final resolved = await sandbox.resolveNode(path);
        await fileSystem.removePath(resolved.canonical, recursive: recursive);
        return AppliedOperation(
          operationId: operation.id,
          path: path.canonical,
        );
      case AddEnvironment(:final name, :final value):
        environment[name] = value;
        return AppliedOperation(operationId: operation.id);
      case RunArtifactStep(
        :final stepId,
        :final idempotencyKey,
        :final arguments,
      ):
        await stepRunner.run(
          stepId: stepId,
          idempotencyKey: idempotencyKey,
          arguments: arguments,
          environment: {...environment, ...operation.environment},
        );
        return AppliedOperation(operationId: operation.id);
    }
  }

  Future<AppliedOperation> _write(
    String operationId,
    RelativePath path,
    List<int> bytes,
    int? mode,
    ApplyPathSandbox sandbox,
  ) async {
    final resolved = await sandbox.resolve(path);
    await fileSystem.ensureDir((await sandbox.parent(path)).canonical);
    await fileSystem.atomicWriteBytes(resolved.canonical, bytes, mode: mode);
    return AppliedOperation(
      operationId: operationId,
      path: path.canonical,
      contentSha256: contentSha256Hex(bytes),
    );
  }

  Future<Map<String, Object?>> _readJson(RootedPath path) async {
    final bytes = await _bytes(path);
    if (bytes == null) return {};
    return codec.decodeJson(bytes);
  }

  Future<Map<String, Object?>> _readToml(RootedPath path) async {
    final bytes = await _bytes(path);
    if (bytes == null) return {};
    return codec.decodeToml(bytes);
  }

  PlanBlob _blob(Map<String, PlanBlob> blobs, String digest) =>
      blobs[digest] ??
      (throw PlanApplyException('Missing blob $digest', code: 'missing_blob'));

  Future<void> verifyCompleted(ApplyPlan plan, ApplyJournalEntry entry) async {
    final operation = plan.operations.firstWhere(
      (op) => op.id == entry.operationId,
    );
    if (!entry.completed &&
        operation is! AddEnvironment &&
        !_isAtomicWrite(operation)) {
      throw PlanApplyException(
        'Operation ${operation.id} requires explicit recovery',
        code: 'needs_recovery',
        needsRecovery: true,
      );
    }
    if (!entry.completed ||
        operation is AddEnvironment ||
        operation is RunArtifactStep) {
      return;
    }
    final path = operationPath(operation);
    if (path == null) {
      return;
    }
    final sandbox = ApplyPathSandbox(fileSystem: fileSystem, plan: plan);
    final resolved =
        operation is RemovePath ||
            operation is LinkDirectory ||
            operation is MaterializeDirectory ||
            operation is EnsureDirectory ||
            operation is RenamePath ||
            operation is SymlinkPath ||
            operation is CopyDirectory
        ? await sandbox.resolveNode(path)
        : await sandbox.resolve(path);
    switch (operation) {
      case EnsureDirectory():
        if (!(await fileSystem.stat(resolved.canonical)).isDirectory) {
          throw const PlanApplyException(
            'Directory is missing',
            code: 'journal_drift',
          );
        }
      case RenamePath():
        if (!(await fileSystem.stat(resolved.canonical)).exists) {
          throw const PlanApplyException(
            'Renamed destination is missing',
            code: 'journal_drift',
          );
        }
      case SymlinkPath(:final target):
        if (await fileSystem.readSymlinkTarget(resolved.canonical) !=
            target.canonical) {
          throw const PlanApplyException(
            'Link target drifted',
            code: 'journal_drift',
          );
        }
      case CopyDirectory():
        if (!(await fileSystem.stat(resolved.canonical)).isDirectory) {
          throw const PlanApplyException(
            'Copied directory is missing',
            code: 'journal_drift',
          );
        }
      case CopyFile():
        if (entry.resultSha256 == null ||
            await _digestOf(resolved) != entry.resultSha256) {
          throw const PlanApplyException(
            'Copied file drifted',
            code: 'journal_drift',
          );
        }
      case RemovePath():
        if ((await fileSystem.stat(resolved.canonical)).exists) {
          throw const PlanApplyException(
            'Removed path exists again',
            code: 'journal_drift',
          );
        }
      case LinkDirectory(:final target):
        final expectedTarget = await sandbox.linkTarget(path, target);
        if (await fileSystem.readSymlinkTarget(resolved.canonical) !=
            expectedTarget) {
          throw const PlanApplyException(
            'Link target drifted',
            code: 'journal_drift',
          );
        }
      case MaterializeDirectory(:final source):
        final link = await fileSystem.readSymlinkTarget(resolved.canonical);
        if (link != null && link != source.canonical) {
          throw const PlanApplyException(
            'Materialized link target drifted',
            code: 'journal_drift',
          );
        }
        if (link == null &&
            !(await fileSystem.stat(resolved.canonical)).isDirectory) {
          throw const PlanApplyException(
            'Materialized directory is missing',
            code: 'journal_drift',
          );
        }
      case WriteJson() ||
          MergeJson() ||
          WriteToml() ||
          MergeToml() ||
          WriteText() ||
          WriteBytes() ||
          WriteScript():
        if (entry.resultSha256 == null ||
            await _digestOf(resolved) != entry.resultSha256) {
          throw PlanApplyException(
            'Written content drifted: ${operation.id}',
            code: 'journal_drift',
          );
        }
      case AddEnvironment() || RunArtifactStep():
        break;
    }
  }
}

bool _isAtomicWrite(ConfigOperation operation) => switch (operation) {
  WriteJson() ||
  MergeJson() ||
  WriteToml() ||
  MergeToml() ||
  WriteText() ||
  WriteBytes() ||
  WriteScript() => true,
  LinkDirectory() ||
  MaterializeDirectory() ||
  EnsureDirectory() ||
  RenamePath() ||
  SymlinkPath() ||
  CopyFile() ||
  CopyDirectory() ||
  RemovePath() ||
  AddEnvironment() ||
  RunArtifactStep() => false,
};

String contentSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
