import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class WorkspaceTrustProvisioner {
  const WorkspaceTrustProvisioner({
    required this.codec,
    required this.fileSystem,
  });

  final TrustPolicyCodec codec;
  final AgentWritableFileSystem fileSystem;

  /// Addressing comes from the filesystem that will hold the document. Asking
  /// the caller would let a seat declare a convention for a root it does not
  /// own, which is how the Windows `trust_root_invalid` failure happened.
  PathAddressing get _addressing => fileSystem.addressing;

  Future<ApplyPlan> build(
    TrustPolicy policy, {
    required String configRoot,
  }) async {
    // A disabled policy is a no-op: it must not validate the root or touch the
    // filesystem. ACP/headless/TUI seats request `TrustPolicy.empty`, so the
    // only cost of a disabled policy is one empty plan.
    if (!policy.enabled) {
      return ApplyPlan(
        workRoot: RootedPath.inPlane(configRoot, addressing: _addressing),
        operations: const [],
      );
    }
    final pathContext = fileSystem.pathContext;
    if (configRoot.trim().isEmpty ||
        !SecretRequirement.isSafeRelativePath(codec.relativePath)) {
      throw const PlanApplyException(
        'Trust config root and codec path must be absolute and relative respectively',
        code: 'trust_root_invalid',
      );
    }
    final RootedPath rootedRoot;
    final RelativePath relativePath;
    try {
      // The value types are what decide "absolute" and "relative" here; the
      // only job left is to keep the existing error code for callers.
      rootedRoot = RootedPath.inPlane(configRoot, addressing: _addressing);
      relativePath = RelativePath.parse(
        codec.relativePath,
        addressing: _addressing,
      );
    } on PathFormatException {
      throw const PlanApplyException(
        'Trust config root and codec path must be absolute and relative respectively',
        code: 'trust_root_invalid',
      );
    }

    final directories = _directories(policy);
    if (directories.isEmpty) {
      throw const PlanApplyException(
        'Enabled trust policy requires at least one directory',
        code: 'trust_directories_missing',
      );
    }

    final canonicalRoot = pathContext.normalize(
      await fileSystem.canonicalPath(configRoot),
    );
    final documentPath = rootedRoot.child(relativePath);
    final canonicalDocumentPath = pathContext.normalize(
      await fileSystem.canonicalPath(documentPath.canonical),
    );
    // Containment is segment-wise and case-folded by the value type; comparing
    // the canonical spellings with `isWithin` would be a second implementation.
    final canonicalRootPath = RootedPath.inPlane(
      canonicalRoot,
      addressing: _addressing,
    );
    final canonicalDocument = RootedPath.inPlane(
      canonicalDocumentPath,
      addressing: _addressing,
    );
    if (!canonicalRootPath.contains(canonicalDocument)) {
      throw const PlanApplyException(
        'Trust document resolves outside the config root',
        code: 'trust_path_escape',
      );
    }
    final stat = await fileSystem.stat(canonicalDocumentPath);
    if (stat.exists && !stat.isFile) {
      throw const PlanApplyException(
        'Trust document path is not a file',
        code: 'trust_document_invalid',
      );
    }
    final currentBytes = stat.exists
        ? await fileSystem.readBytes(canonicalDocumentPath)
        : null;
    final current = currentBytes == null ? null : codec.decode(currentBytes);
    final document = codec.merge(
      current,
      TrustPolicy(enabled: true, directories: directories),
    );
    final plan = codec.createPlan(
      document,
      configRoot: configRoot,
      addressing: _addressing,
    );
    if (plan is! ApplyPlan ||
        plan.workRoot != rootedRoot ||
        plan.operations.isEmpty) {
      throw const PlanApplyException(
        'Trust codec must produce a non-empty ApplyPlan at the requested root',
        code: 'trust_plan_invalid',
      );
    }
    final expectedPrecondition = currentBytes == null
        ? PathAbsent(path: relativePath)
        : PathIsFile(
            path: relativePath,
            sha256: PlanBlob.fromBytes(currentBytes).digest,
          );
    return ApplyPlan(
      workRoot: plan.workRoot,
      operations: plan.operations,
      blobs: plan.blobs,
      // The provisioner owns the read-to-write precondition for merged bytes.
      preconditions: [
        expectedPrecondition,
        ...plan.preconditions.where(
          (precondition) => precondition.path != relativePath,
        ),
      ],
      protocolVersion: plan.protocolVersion,
    );
  }

  List<String> _directories(TrustPolicy policy) {
    final directories = <String>[];
    final seen = <String>{};
    for (final raw in policy.directories) {
      final directory = raw.trim();
      if (directory.isNotEmpty && seen.add(directory)) {
        directories.add(directory);
      }
    }
    return List.unmodifiable(directories);
  }
}
