import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class ApplyPathSandbox {
  ApplyPathSandbox({required this.fileSystem, required this.plan});

  final AgentWritableFileSystem fileSystem;
  final ApplyPlan plan;

  /// The plan carries no convention; the filesystem it is applied through
  /// does. Deriving it here is what keeps a declared style from disagreeing
  /// with the plane that actually resolves the paths.
  PathAddressing get _addressing => fileSystem.addressing;

  late final p.Context _context = p.Context(
    style: _addressing == PathAddressing.windows
        ? p.Style.windows
        : p.Style.posix,
  );
  String? _root;

  Future<void> initialize() async {
    if (_root != null) return;
    if (!_context.isAbsolute(plan.workRoot)) {
      throw PlanApplyException(
        'workRoot must be absolute: ${plan.workRoot}',
        code: 'invalid_work_root',
      );
    }
    final root = await fileSystem.canonicalPath(plan.workRoot);
    final stat = await fileSystem.stat(root);
    if (!stat.exists || !stat.isDirectory) {
      throw PlanApplyException(
        'workRoot must be an existing directory: ${plan.workRoot}',
        code: 'invalid_work_root',
      );
    }
    _root = _context.normalize(root);
  }

  Future<void> validatePlan() async {
    if (plan.protocolVersion != applyPlanProtocolVersion) {
      throw const PlanApplyException(
        'Unsupported ApplyPlan version',
        code: 'unsupported_version',
      );
    }
    await initialize();
    final ids = <String>{};
    final blobs = <String>{};
    for (final blob in plan.blobs) {
      if (!blob.contentAddressed || !blobs.add(blob.digest)) {
        throw const PlanApplyException(
          'Invalid or duplicate content-addressed blob',
          code: 'invalid_blob',
        );
      }
    }
    for (final operation in plan.operations) {
      if (operation.id.trim().isEmpty || !ids.add(operation.id)) {
        throw const PlanApplyException(
          'Duplicate or empty operation id',
          code: 'invalid_operation_id',
        );
      }
      final path = operationPath(operation);
      if (path != null) {
        _validateRelative(path);
      }
      final digest = operationBlobDigest(operation);
      if (digest != null && !blobs.contains(digest)) {
        throw PlanApplyException('Missing blob $digest', code: 'missing_blob');
      }
      if (operation is AddEnvironment &&
          !_validEnvironmentName(operation.name)) {
        throw const PlanApplyException(
          'Invalid environment variable name',
          code: 'invalid_environment',
        );
      }
      if (operation is LinkDirectory) {
        _validateRelative(operation.target);
      }
      if (operation is MaterializeDirectory) {
        _validateExternalSource(operation.source);
      }
      if (operation is CopyFile) {
        _validateExternalSource(operation.source);
      }
      if (operation is CopyDirectory) {
        _validateExternalSource(operation.source);
      }
      if (operation is RenamePath) {
        _validateRelative(operation.from);
      }
      if (operation is SymlinkPath) {
        _validateSymlinkTarget(operation.target);
      }
      if (operation is RunArtifactStep &&
          (operation.stepId.trim().isEmpty ||
              operation.idempotencyKey.trim().isEmpty)) {
        throw const PlanApplyException(
          'Artifact step requires an idempotency key',
          code: 'invalid_idempotency_key',
        );
      }
    }
    for (final precondition in plan.preconditions) {
      _validateRelative(precondition.path);
    }
    await _validateCanonicalPaths();
  }

  Future<void> _validateCanonicalPaths() async {
    for (final operation in plan.operations) {
      final path = operationPath(operation);
      if (path != null) {
        // Destructive path ops may target a symlink whose final component
        // points outside the workRoot (stale shared-resource links); only the
        // parent has to stay inside.
        if (operation is LinkDirectory ||
            operation is MaterializeDirectory ||
            operation is EnsureDirectory ||
            operation is RenamePath ||
            operation is SymlinkPath ||
            operation is CopyDirectory ||
            operation is RemovePath) {
          await parent(path);
        } else {
          await resolve(path);
        }
      }
      if (operation is LinkDirectory) {
        await resolve(operation.target);
      }
      if (operation is RenamePath) {
        await parent(operation.from);
      }
    }
    for (final precondition in plan.preconditions) {
      await resolve(precondition.path);
    }
  }

  Future<String> resolve(String relativePath) async {
    await initialize();
    _validateRelative(relativePath);
    final candidate = _context.join(_root!, relativePath);
    final canonical = _context.normalize(
      await fileSystem.canonicalPath(candidate),
    );
    if (!_withinRoot(canonical)) {
      throw const PlanApplyException(
        'Path escapes workRoot',
        code: 'path_escape',
      );
    }
    return candidate;
  }

  /// Resolves [relativePath] without following a symlink in its final
  /// component. Destructive operations (remove/replace a link) must not be
  /// rejected just because an existing link points outside the workRoot;
  /// replacing it is safe.
  Future<String> resolveNode(String relativePath) async {
    await initialize();
    _validateRelative(relativePath);
    final normalized = _context.normalize(relativePath);
    return _context.join(
      await parent(relativePath),
      _context.basename(normalized),
    );
  }

  Future<String> linkTarget(String linkPath, String targetPath) async {
    final resolvedTarget = await resolve(targetPath);
    final parentPath = await parent(linkPath);
    return _context.relative(resolvedTarget, from: parentPath);
  }

  Future<String> parent(String relativePath) async {
    await initialize();
    _validateRelative(relativePath);
    final normalized = _context.normalize(relativePath);
    final parent = _context.dirname(_context.join(_root!, normalized));
    final canonical = _context.normalize(
      await fileSystem.canonicalPath(parent),
    );
    if (!_withinRoot(canonical)) {
      throw const PlanApplyException(
        'Parent path escapes workRoot',
        code: 'path_escape',
      );
    }
    return canonical;
  }

  void _validateRelative(String path) {
    if (path.isEmpty || path.contains('\x00') || _context.isAbsolute(path)) {
      throw const PlanApplyException(
        'Operation path must be relative',
        code: 'invalid_path',
      );
    }
    if ((_addressing == PathAddressing.posix && path.contains(r'\')) ||
        RegExp(r'^[A-Za-z]:').hasMatch(path) ||
        path.startsWith(r'\\')) {
      throw const PlanApplyException(
        'Drive and UNC paths are not allowed',
        code: 'invalid_path',
      );
    }
    final parts = _context.split(path);
    if (parts.contains('..') || parts.contains('.')) {
      throw const PlanApplyException(
        'Path contains dot segments',
        code: 'invalid_path',
      );
    }
    final normalized = _context.normalize(path);
    if (normalized == '.' || !_withinRoot(_context.join(_root!, normalized))) {
      throw const PlanApplyException(
        'Path escapes workRoot',
        code: 'path_escape',
      );
    }
    if (parts.any(
      (part) => RegExp(
        r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
        caseSensitive: false,
      ).hasMatch(part),
    )) {
      throw const PlanApplyException(
        'Windows device path is not allowed',
        code: 'invalid_path',
      );
    }
  }

  /// [MaterializeDirectory.source] lives outside the workRoot by design; it
  /// only has to be a dot-free absolute path on the target plane.
  void _validateExternalSource(String source) {
    if (source.isEmpty ||
        source.contains('\x00') ||
        !_context.isAbsolute(source)) {
      throw const PlanApplyException(
        'Materialize source must be an absolute path',
        code: 'invalid_path',
      );
    }
    if (_addressing == PathAddressing.posix && source.contains(r'\')) {
      throw const PlanApplyException(
        'Materialize source mixes path separators',
        code: 'invalid_path',
      );
    }
    if (source.startsWith(r'\\')) {
      throw const PlanApplyException(
        'UNC paths are not allowed',
        code: 'invalid_path',
      );
    }
    final parts = _context.split(source);
    if (parts.contains('..') || parts.contains('.')) {
      throw const PlanApplyException(
        'Materialize source contains dot segments',
        code: 'invalid_path',
      );
    }
  }

  void _validateSymlinkTarget(String target) {
    if (target.isEmpty || target.contains('\x00')) {
      throw const PlanApplyException(
        'Symlink target must be non-empty',
        code: 'invalid_path',
      );
    }
    if (_context.isAbsolute(target)) {
      _validateExternalSource(target);
      return;
    }
    _validateRelative(target);
  }

  bool _withinRoot(String path) {
    final root = _context.normalize(_root!);
    final normalized = _context.normalize(path);
    return normalized == root || _context.isWithin(root, normalized);
  }

  bool _validEnvironmentName(String name) =>
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);
}

String? operationPath(ConfigOperation operation) => switch (operation) {
  RenamePath(:final to) => to,
  WriteJson(:final path) ||
  MergeJson(:final path) ||
  WriteToml(:final path) ||
  MergeToml(:final path) ||
  WriteText(:final path) ||
  WriteBytes(:final path) ||
  LinkDirectory(:final path) ||
  MaterializeDirectory(:final path) ||
  EnsureDirectory(:final path) ||
  SymlinkPath(:final path) ||
  CopyFile(:final path) ||
  CopyDirectory(:final path) ||
  RemovePath(:final path) ||
  WriteScript(:final path) => path,
  AddEnvironment() || RunArtifactStep() => null,
};

Iterable<String> operationPaths(ConfigOperation operation) =>
    operation is RenamePath
    ? [operation.from, operation.to]
    : [if (operationPath(operation) case final path?) path];

String? operationBlobDigest(ConfigOperation operation) => switch (operation) {
  WriteJson(:final blobDigest) ||
  MergeJson(:final blobDigest) ||
  WriteToml(:final blobDigest) ||
  MergeToml(:final blobDigest) ||
  WriteText(:final blobDigest) ||
  WriteBytes(:final blobDigest) ||
  WriteScript(:final blobDigest) => blobDigest,
  LinkDirectory() ||
  MaterializeDirectory() ||
  EnsureDirectory() ||
  RenamePath() ||
  SymlinkPath() ||
  CopyFile() ||
  CopyDirectory() ||
  RemovePath() ||
  AddEnvironment() ||
  RunArtifactStep() => null,
};
