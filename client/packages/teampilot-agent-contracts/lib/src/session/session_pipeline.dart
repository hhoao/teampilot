import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../apply_plan.dart';
import '../apply_ports.dart';
import '../config_operation.dart';
import '../launch_target.dart';
import '../resource_diagnostic.dart';
import 'session_contracts.dart';

/// Builds the base logical config plan for a resolved session context.
///
/// This session-side seam keeps contracts independent of the runtime package;
/// the host can adapt the resource assembler's builder to this interface.
abstract interface class SessionConfigPlanBuilder {
  ApplyPlan build(SessionContext context);
}

/// Inputs for one session orchestration pass.
final class SessionPipelineRequest {
  const SessionPipelineRequest({required this.context, required this.applier});

  final SessionContext context;
  final PlanApplier applier;
}

/// Pure orchestration of the fixed session stages.
///
/// The merged session plan is applied once before ordered [PostApplyHook]
/// capabilities receive the same injected applier for follow-up work.
final class SessionPipeline {
  SessionPipeline({
    required AgentRegistry registry,
    required AgentId agentId,
    required SessionConfigPlanBuilder configPlanBuilder,
  }) : _registry = registry,
       _agentId = agentId,
       _configPlanBuilder = configPlanBuilder;

  final AgentRegistry _registry;
  final AgentId _agentId;
  final SessionConfigPlanBuilder _configPlanBuilder;

  /// Runs persist through post-apply, preserving capability registration order.
  Future<SessionResult> run(SessionPipelineRequest request) async {
    _validateAgent(request.context);
    final definition = _registry.require(_agentId);
    final lifecycle = _required<SessionLifecycle>(definition, 'lifecycle');
    final layout = _required<SessionLayout>(definition, 'layout');
    final home = _required<SessionHomePreparation>(definition, 'home');
    final postApplyHooks = _registry
        .capabilitiesOf<PostApplyHook>(_agentId)
        .toList(growable: false);

    final persisted = await lifecycle.ensurePersisted(request.context);
    if (persisted.blocked) return persisted;

    final initialized = await lifecycle.initialize(request.context);
    if (initialized.blocked) {
      return _combineResults([persisted, initialized]);
    }

    final layoutRequest = SessionLayoutRequest(context: request.context);
    final resolvedContext = request.context.withPaths(
      layout.resolve(layoutRequest),
    );
    final resolvedLayoutRequest = SessionLayoutRequest(
      context: resolvedContext,
    );
    final hookPaths = layout.hookPaths(resolvedLayoutRequest);
    final homePlan = home.prepare(
      SessionHomePreparationRequest(
        context: resolvedContext,
        hookPaths: hookPaths,
      ),
    );

    final basePlan = _configPlanBuilder.build(resolvedContext);
    final plan = _mergeConfigPlans(basePlan, homePlan);
    final applied = await request.applier.apply(plan);
    if (applied.status == ApplyStatus.needsRecovery) {
      return _combineResults(
        [persisted, initialized],
        phase: SessionPhase.degraded,
        blocked: true,
        diagnostics: applied.diagnostics,
      );
    }
    final postApplyContext = PostApplyContext(
      applier: request.applier,
      context: resolvedContext,
      plan: plan,
    );
    for (final hook in postApplyHooks) {
      await hook.run(postApplyContext);
    }

    return _combineResults(
      [persisted, initialized],
      phase: initialized.phase == SessionPhase.degraded
          ? SessionPhase.degraded
          : SessionPhase.ready,
      diagnostics: applied.diagnostics,
    );
  }

  /// Captures a native handle at close time; absent strategy means no handle.
  Future<NativeSessionHandle?> captureResume(
    SessionCloseContext context,
  ) async {
    _validateAgent(context.context);
    final strategies = _registry
        .capabilitiesOf<SessionResumeStrategy>(_agentId)
        .toList(growable: false);
    if (strategies.length > 1) {
      throw AgentConfigurationException(
        '${_agentId.value}: expected at most one session resume strategy',
      );
    }
    return strategies.isEmpty ? null : strategies.single.capture(context);
  }

  void _validateAgent(SessionContext context) {
    if (context.scope.agentId != _agentId) {
      throw AgentConfigurationException(
        '${_agentId.value}: session context belongs to '
        '${context.scope.agentId.value}',
      );
    }
  }

  T _required<T extends AgentCapability>(
    AgentDefinition definition,
    String name,
  ) {
    final matches = _registry
        .capabilitiesOf<T>(_agentId)
        .toList(growable: false);
    if (matches.length != 1) {
      throw AgentConfigurationException(
        '${definition.id.value}: required session $name capability $T has '
        '${matches.length} implementations; expected exactly one',
      );
    }
    return matches.single;
  }

  SessionResult _combineResults(
    Iterable<SessionResult> results, {
    SessionPhase? phase,
    bool blocked = false,
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) {
    final snapshot = results.toList(growable: false);
    return SessionResult(
      phase: phase ?? snapshot.last.phase,
      warnings: [for (final result in snapshot) ...result.warnings],
      blocked: blocked || snapshot.any((result) => result.blocked),
      diagnostics: [
        for (final result in snapshot) ...result.diagnostics,
        ...diagnostics,
      ],
    );
  }
}

ApplyPlan _mergeConfigPlans(ApplyPlan base, ConfigPlan home) {
  if (home is! ApplyPlan ||
      base.workRoot != home.workRoot ||
      base.pathStyle != home.pathStyle ||
      base.protocolVersion != home.protocolVersion) {
    throw const PlanApplyException(
      'Session home plan must match the base ApplyPlan root, path style, and version',
      code: 'session_plan_mismatch',
    );
  }
  final operations = <ConfigOperation>[];
  final operationIds = <String>{};
  final blobs = <String, PlanBlob>{};

  for (final plan in [base, home]) {
    for (final operation in plan.operations) {
      if (operation.id.trim().isEmpty || !operationIds.add(operation.id)) {
        throw PlanApplyException(
          'Duplicate or empty config operation id: ${operation.id}',
          code: 'invalid_operation_id',
        );
      }
      operations.add(operation);
    }
    for (final blob in plan.blobs) {
      final previous = blobs[blob.digest];
      if (previous != null && !_sameBytes(previous.bytes, blob.bytes)) {
        throw PlanApplyException(
          'Blob digest collision: ${blob.digest}',
          code: 'blob_digest_collision',
        );
      }
      blobs[blob.digest] = blob;
    }
  }

  return ApplyPlan(
    workRoot: base.workRoot,
    pathStyle: base.pathStyle,
    operations: operations,
    blobs: blobs.values,
    preconditions: [...base.preconditions, ...home.preconditions],
    protocolVersion: base.protocolVersion,
  );
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}
