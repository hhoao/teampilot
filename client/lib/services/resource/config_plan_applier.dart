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
    await fs.ensureDir(plan.workRoot.canonical);
    final interpreter = PlanInterpreter(
      fileSystem: fs,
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
