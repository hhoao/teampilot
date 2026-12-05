import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import '../apply_plan.dart';
import '../apply_ports.dart';
import '../launch_target.dart';
import '../resource_diagnostic.dart';

/// Stable identity of one persisted agent session.
final class SessionScope extends Equatable {
  const SessionScope({
    required this.agentId,
    required this.workspaceId,
    required this.sessionId,
    this.memberId,
    this.teamId,
  });

  final AgentId agentId;
  final String workspaceId;
  final String sessionId;
  final String? memberId;
  final String? teamId;

  @override
  List<Object?> get props => [
    agentId,
    workspaceId,
    sessionId,
    memberId,
    teamId,
  ];
}

/// Lifecycle phases reported by session capabilities.
enum SessionPhase { persisted, auth, config, overlay, ready, degraded }

/// Fixed orchestration order for session contributions.
enum SessionStage {
  persist,
  initialize,
  layout,
  prepareHome,
  apply,
  postApply,
  resume,
}

/// Paths needed to prepare one session, without a filesystem capability.
final class SessionPaths extends Equatable {
  const SessionPaths({
    required this.basePath,
    required this.configDirectory,
    required this.homeRoot,
    required this.hooksDirectory,
    this.configPath,
  });

  final String basePath;
  final String configDirectory;
  final String homeRoot;
  final String hooksDirectory;
  final String? configPath;

  @override
  List<Object?> get props => [
    basePath,
    configDirectory,
    homeRoot,
    hooksDirectory,
    configPath,
  ];
}

/// Typed destinations for hook materialization.
final class SessionHookPaths extends Equatable {
  const SessionHookPaths({required this.hooksDirectory, this.configPath});

  final String hooksDirectory;
  final String? configPath;

  @override
  List<Object?> get props => [hooksDirectory, configPath];
}

/// Pure session inputs shared by the narrow capabilities.
final class SessionContext extends Equatable {
  const SessionContext({
    required this.scope,
    required this.paths,
    required this.crossMachine,
    this.providerId,
    this.credentialBasePath,
  });

  final SessionScope scope;
  final SessionPaths paths;
  final bool crossMachine;
  final String? providerId;
  final String? credentialBasePath;

  SessionContext withPaths(SessionPaths paths) => SessionContext(
    scope: scope,
    paths: paths,
    crossMachine: crossMachine,
    providerId: providerId,
    credentialBasePath: credentialBasePath,
  );

  @override
  List<Object?> get props => [
    scope,
    paths,
    crossMachine,
    providerId,
    credentialBasePath,
  ];
}

/// Immutable outcome of a lifecycle operation.
final class SessionResult extends Equatable {
  SessionResult({
    this.phase = SessionPhase.ready,
    Iterable<String> warnings = const [],
    this.blocked = false,
    Iterable<AgentDiagnostic> diagnostics = const [],
  }) : warnings = List<String>.unmodifiable(warnings),
       diagnostics = List<AgentDiagnostic>.unmodifiable(diagnostics);

  final SessionPhase phase;
  final List<String> warnings;
  final bool blocked;
  final List<AgentDiagnostic> diagnostics;

  @override
  List<Object?> get props => [phase, warnings, blocked, diagnostics];
}

/// Explicit connect decision; a denied gate always carries its reason.
final class SessionGateDecision extends Equatable {
  const SessionGateDecision({required this.allowed, this.reason});

  final bool allowed;
  final String? reason;

  @override
  List<Object?> get props => [allowed, reason];
}

/// Inputs for resolving a session layout.
final class SessionLayoutRequest extends Equatable {
  const SessionLayoutRequest({required this.context});

  final SessionContext context;

  @override
  List<Object?> get props => [context];
}

/// Inputs for preparing the session-home config contribution.
final class SessionHomePreparationRequest extends Equatable {
  const SessionHomePreparationRequest({
    required this.context,
    required this.hookPaths,
  });

  final SessionContext context;
  final SessionHookPaths hookPaths;

  @override
  List<Object?> get props => [context, hookPaths];
}

/// Close-time inputs for native session handle capture.
final class SessionCloseContext extends Equatable {
  const SessionCloseContext({required this.context, this.reason});

  final SessionContext context;
  final String? reason;

  @override
  List<Object?> get props => [context, reason];
}

/// The complete post-apply seam; no host filesystem is exposed.
final class PostApplyContext {
  const PostApplyContext({
    required this.applier,
    required this.context,
    required this.plan,
  });

  final PlanApplier applier;
  final SessionContext context;
  final ConfigPlan plan;
}

/// Persistence, phased initialization, finalization and connect gating.
abstract interface class SessionLifecycle implements AgentCapability {
  Future<SessionResult> ensurePersisted(SessionContext context);

  Future<SessionResult> initialize(
    SessionContext context, {
    SessionPhase targetPhase = SessionPhase.ready,
  });

  Future<void> finalize(SessionContext context);

  SessionGateDecision gateConnect(SessionContext context);

  SessionPhase? peekPhase(SessionContext context);
}

/// Resolves session paths and hook destinations without touching disk.
abstract interface class SessionLayout implements AgentCapability {
  SessionPaths resolve(SessionLayoutRequest request);

  SessionHookPaths hookPaths(SessionLayoutRequest request);
}

/// Produces a logical config plan for the isolated session home.
abstract interface class SessionHomePreparation implements AgentCapability {
  ConfigPlan prepare(SessionHomePreparationRequest request);
}

/// Captures a native handle only when a session is closing.
abstract interface class SessionResumeStrategy implements AgentCapability {
  Future<NativeSessionHandle?> capture(SessionCloseContext context);
}

/// Runs optional post-apply work through the injected applier only.
abstract interface class PostApplyHook implements AgentCapability {
  Future<void> run(PostApplyContext context);
}
