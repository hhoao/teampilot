import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class WorkspaceTrustProvisioner {
  const WorkspaceTrustProvisioner({
    required this.codec,
    required this.fileSystem,
  });

  final TrustPolicyCodec codec;
  final AgentCanonicalFileSystem fileSystem;

  Future<ApplyPlan> build(
    TrustPolicy policy, {
    required String configRoot,
    required PlanPathStyle pathStyle,
  }) async {
    final pathContext = p.Context(
      style: pathStyle == PlanPathStyle.windows
          ? p.Style.windows
          : p.Style.posix,
    );
    if (configRoot.trim().isEmpty ||
        !pathContext.isAbsolute(configRoot) ||
        !SecretRequirement.isSafeRelativePath(codec.relativePath)) {
      throw const PlanApplyException(
        'Trust config root and codec path must be absolute and relative respectively',
        code: 'trust_root_invalid',
      );
    }
    if (!policy.enabled) {
      return ApplyPlan(
        workRoot: configRoot,
        pathStyle: pathStyle,
        operations: const [],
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
    final documentPath = pathContext.join(configRoot, codec.relativePath);
    final canonicalDocumentPath = pathContext.normalize(
      await fileSystem.canonicalPath(documentPath),
    );
    if (!pathContext.isWithin(canonicalRoot, canonicalDocumentPath)) {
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
      pathStyle: pathStyle,
    );
    if (plan is! ApplyPlan ||
        plan.workRoot != configRoot ||
        plan.pathStyle != pathStyle ||
        plan.operations.isEmpty) {
      throw const PlanApplyException(
        'Trust codec must produce a non-empty ApplyPlan at the requested root',
        code: 'trust_plan_invalid',
      );
    }
    final expectedPrecondition = currentBytes == null
        ? PathAbsent(path: codec.relativePath)
        : PathIsFile(
            path: codec.relativePath,
            sha256: PlanBlob.fromBytes(currentBytes).digest,
          );
    return ApplyPlan(
      workRoot: plan.workRoot,
      pathStyle: plan.pathStyle,
      operations: plan.operations,
      blobs: plan.blobs,
      // The provisioner owns the read-to-write precondition for merged bytes.
      preconditions: [
        expectedPrecondition,
        ...plan.preconditions.where(
          (precondition) => !_samePath(
            precondition.path,
            codec.relativePath,
            pathContext,
            pathStyle,
          ),
        ),
      ],
      protocolVersion: plan.protocolVersion,
    );
  }

  bool _samePath(
    String left,
    String right,
    p.Context context,
    PlanPathStyle pathStyle,
  ) {
    final normalizedLeft = context.normalize(left);
    final normalizedRight = context.normalize(right);
    return pathStyle == PlanPathStyle.windows
        ? normalizedLeft.toLowerCase() == normalizedRight.toLowerCase()
        : normalizedLeft == normalizedRight;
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
