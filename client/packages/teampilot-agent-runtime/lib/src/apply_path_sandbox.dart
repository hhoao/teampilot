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

  /// Used only to spell a symlink body, which is a relative path the OS
  /// resolves later and therefore needs the plane's separators.
  late final p.Context _context = p.Context(
    style: _addressing == PathAddressing.windows
        ? p.Style.windows
        : p.Style.posix,
  );

  /// [ApplyPlan.workRoot] in the spelling the plan declares. Paths returned by
  /// [resolve]/[parent] are built from this root so a plan applied through a
  /// staging filesystem keeps recording the same names the capability wrote.
  RootedPath? _root;

  /// Canonical form of the work root, used only for containment checks.
  ///
  /// An ancestor of the root can itself be a symlink (macOS `/var` →
  /// `/private/var`). Candidates are resolved before the check, so comparing
  /// them against the raw root would reject every path; comparing against the
  /// canonical root keeps the check meaningful without rewriting what the
  /// caller writes.
  RootedPath? _canonicalRoot;

  Future<void> initialize() async {
    if (_root != null) return;
    // A plan names the plane it was built for. Applying it through a filesystem
    // that addresses paths differently is never a translation: `C:\x` is not a
    // relative POSIX path, and a slash spelling is not the same file. Failing
    // here keeps the mismatch from surfacing later as a stray write or an
    // uncaught PathFormatException inside resolve().
    if (plan.workRoot.addressing != _addressing) {
      throw PlanApplyException(
        'Plan was built for ${plan.workRoot.addressing.name} but the '
        'filesystem addresses ${_addressing.name}',
        code: 'plane_mismatch',
      );
    }
    final canonical = await fileSystem.canonicalPath(plan.workRoot.canonical);
    final stat = await fileSystem.stat(canonical);
    if (!stat.exists || !stat.isDirectory) {
      throw PlanApplyException(
        'workRoot must be an existing directory: ${plan.workRoot.canonical}',
        code: 'invalid_work_root',
      );
    }
    _canonicalRoot = RootedPath.inPlane(canonical, addressing: _addressing);
    _root = plan.workRoot;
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
      switch (operation) {
        case MaterializeDirectory(:final source) ||
            CopyFile(:final source) ||
            CopyDirectory(:final source):
          _validateExternalSource(source);
        case SymlinkPath(:final target):
          _validateSymlinkTarget(target);
        case RunArtifactStep(:final stepId, :final idempotencyKey):
          if (stepId.trim().isEmpty || idempotencyKey.trim().isEmpty) {
            throw const PlanApplyException(
              'Artifact step requires an idempotency key',
              code: 'invalid_idempotency_key',
            );
          }
        case WriteJson() ||
            MergeJson() ||
            WriteToml() ||
            MergeToml() ||
            WriteText() ||
            WriteBytes() ||
            LinkDirectory() ||
            EnsureDirectory() ||
            RenamePath() ||
            RemovePath() ||
            WriteScript() ||
            AddEnvironment():
          break;
      }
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

  /// The candidate path (not its canonical form): a write must land on the
  /// requested path, never through an existing link.
  Future<RootedPath> resolve(RelativePath path) async {
    await initialize();
    final candidate = _root!.child(path);
    final canonical = await fileSystem.canonicalPath(candidate.canonical);
    if (!_canonicalRoot!.contains(_inPlane(canonical))) {
      throw const PlanApplyException(
        'Path escapes workRoot',
        code: 'path_escape',
      );
    }
    return candidate;
  }

  /// Resolves [path] without following a symlink in its final component.
  /// Destructive operations (remove/replace a link) must not be rejected just
  /// because an existing link points outside the workRoot; replacing it is
  /// safe.
  Future<RootedPath> resolveNode(RelativePath path) async {
    await initialize();
    final parentPath = await parent(path);
    return parentPath.child(
      RelativePath.parse(path.segments.last, addressing: _addressing),
    );
  }

  Future<String> linkTarget(
    RelativePath linkPath,
    RelativePath targetPath,
  ) async {
    final resolvedTarget = await resolve(targetPath);
    final parentPath = await parent(linkPath);
    return _context.relative(
      resolvedTarget.canonical,
      from: parentPath.canonical,
    );
  }

  Future<RootedPath> parent(RelativePath path) async {
    await initialize();
    final relativeParent = path.parent;
    final candidate = relativeParent == null
        ? _root!
        : _root!.child(relativeParent);
    final canonical = await fileSystem.canonicalPath(candidate.canonical);
    if (!_canonicalRoot!.contains(_inPlane(canonical))) {
      throw const PlanApplyException(
        'Parent path escapes workRoot',
        code: 'path_escape',
      );
    }
    return candidate;
  }

  RootedPath _inPlane(String spelled) =>
      RootedPath.inPlane(spelled, addressing: _addressing);

  /// [MaterializeDirectory.source] lives outside the workRoot by design. The
  /// value type already guarantees it is absolute and dot-free; the rules it
  /// cannot express are the ones about the *producer*: a UNC share cannot be
  /// materialised over, and a backslash on a POSIX plane is always a path
  /// spelled for Windows (`\` is a legal filename character there, so the type
  /// cannot reject it).
  void _validateExternalSource(RootedPath source) {
    if (_addressing == PathAddressing.windows &&
        source.root.startsWith(r'\\')) {
      throw const PlanApplyException(
        'UNC paths are not allowed',
        code: 'invalid_path',
      );
    }
    if (_addressing == PathAddressing.posix &&
        source.segments.any((segment) => segment.contains(r'\'))) {
      throw const PlanApplyException(
        'Materialize source mixes path separators',
        code: 'invalid_path',
      );
    }
  }

  /// A [SymlinkTarget] has already decided whether the body is relative or
  /// absolute, and the relative case is fully validated by construction. Only
  /// the absolute case can still be spelled for the wrong plane, so it gets the
  /// same producer checks as any other external source.
  void _validateSymlinkTarget(SymlinkTarget target) {
    switch (target) {
      case RelativeSymlinkTarget():
        return;
      case AbsoluteSymlinkTarget(:final value):
        _validateExternalSource(value);
    }
  }

  bool _validEnvironmentName(String name) =>
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);
}

RelativePath? operationPath(ConfigOperation operation) => switch (operation) {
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

Iterable<RelativePath> operationPaths(ConfigOperation operation) =>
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
