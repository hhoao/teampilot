import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'apply_path_sandbox.dart';
import 'plan_interpreter.dart';

final class LocalPlanApplier implements PlanApplier {
  LocalPlanApplier({
    required this.fileSystem,
    required this.codec,
    required this.stepRunner,
    required this.journal,
    required this.namespace,
  }) : _interpreter = PlanInterpreter(
         fileSystem: fileSystem,
         codec: codec,
         stepRunner: stepRunner,
       );

  final AgentWritableFileSystem fileSystem;
  final StandardConfigFormatCodec codec;
  final ArtifactStepRunner stepRunner;
  final ApplyJournalStore journal;
  final String namespace;
  final PlanInterpreter _interpreter;

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async {
    await _interpreter.validate(plan);
    final root = await fileSystem.canonicalPath(plan.workRoot);
    final key = '$namespace:$root:${plan.digest}';
    return journal.runExclusive(key, () => _applyLocked(plan, key));
  }

  Future<ApplyResult> _applyLocked(ApplyPlan plan, String key) async {
    final latest = <String, ApplyJournalEntry>{};
    for (final entry in await journal.read(key)) {
      if (entry.planDigest != plan.digest) {
        throw const PlanApplyException(
          'Journal plan digest mismatch',
          code: 'journal_drift',
        );
      }
      latest[entry.operationId] = entry;
    }
    if (latest.isEmpty) {
      await _interpreter.checkPreconditions(plan);
    }

    final blobs = {for (final blob in plan.blobs) blob.digest: blob};
    final applied = <AppliedOperation>[];
    final skipped = <String>[];
    final environment = <String, String>{};
    try {
      for (final operation in plan.operations) {
        final entry = latest[operation.id];
        if (entry != null && !_isSuperseded(plan, operation, latest)) {
          await _interpreter.verifyCompleted(plan, entry);
        }
        if (entry?.completed ?? false) {
          skipped.add(operation.id);
          if (operation is AddEnvironment) {
            environment[operation.name] = operation.value;
          }
          continue;
        }
        if (entry == null) {
          await journal.append(
            key,
            ApplyJournalEntry(
              planDigest: plan.digest,
              operationId: operation.id,
              completed: false,
            ),
          );
        }
        final result = await _interpreter.execute(
          plan,
          operation,
          blobs: blobs,
          environment: environment,
        );
        applied.add(result);
        await journal.append(
          key,
          ApplyJournalEntry(
            planDigest: plan.digest,
            operationId: operation.id,
            completed: true,
            path: result.path,
            resultSha256: result.contentSha256,
          ),
        );
      }
    } on PlanApplyException catch (error) {
      if (!error.needsRecovery) rethrow;
      return ApplyResult(
        status: ApplyStatus.needsRecovery,
        applied: applied,
        skipped: skipped,
        environment: environment,
        diagnostics: [
          AgentDiagnostic(code: error.code, message: error.message),
        ],
      );
    }
    return ApplyResult(
      status: ApplyStatus.completed,
      applied: applied,
      skipped: skipped,
      environment: environment,
    );
  }

  bool _isSuperseded(
    ApplyPlan plan,
    ConfigOperation operation,
    Map<String, ApplyJournalEntry> latest,
  ) {
    final path = operationPath(operation);
    if (path == null) return false;
    final normalizedPath = plan.pathStyle == PlanPathStyle.windows
        ? path.toLowerCase()
        : path;
    var seen = false;
    for (final candidate in plan.operations) {
      if (candidate.id == operation.id) {
        seen = true;
        continue;
      }
      if (!seen) continue;
      final candidatePath = operationPath(candidate);
      if (candidatePath == null) continue;
      final normalizedCandidate = plan.pathStyle == PlanPathStyle.windows
          ? candidatePath.toLowerCase()
          : candidatePath;
      if (normalizedCandidate == normalizedPath &&
          (latest[candidate.id]?.completed ?? false)) {
        return true;
      }
    }
    return false;
  }
}
