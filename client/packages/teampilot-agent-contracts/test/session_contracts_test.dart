import 'package:teampilot_agent_contracts/src/apply_plan.dart';
import 'package:teampilot_agent_contracts/src/apply_ports.dart';
import 'package:teampilot_agent_contracts/src/config_operation.dart';
import 'package:teampilot_agent_contracts/src/launch_target.dart';
import 'package:teampilot_agent_contracts/src/path_convention.dart';
import 'package:teampilot_agent_contracts/src/path_value.dart';
import 'package:teampilot_agent_contracts/src/resource_diagnostic.dart';
import 'package:teampilot_agent_contracts/src/session/session_contracts.dart';
import 'package:teampilot_agent_contracts/src/session/session_pipeline.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:test/test.dart';

part 'session_pipeline_cases.dart';

void main() {
  test('session values are immutable and preserve lifecycle stage order', () {
    const scope = SessionScope(
      agentId: _agentId,
      workspaceId: 'workspace',
      sessionId: 'session',
      memberId: 'member',
    );
    final warnings = ['warning'];
    final diagnostics = [const AgentDiagnostic(code: 'info', message: 'info')];
    final result = SessionResult(warnings: warnings, diagnostics: diagnostics);
    warnings.add('late');
    diagnostics.add(const AgentDiagnostic(code: 'late', message: 'late'));

    expect(scope.teamId, isNull);
    expect(result.warnings, ['warning']);
    expect(result.diagnostics, hasLength(1));
    expect(() => result.warnings.add('late'), throwsUnsupportedError);
    expect(SessionPhase.values, [
      SessionPhase.persisted,
      SessionPhase.auth,
      SessionPhase.config,
      SessionPhase.overlay,
      SessionPhase.ready,
      SessionPhase.degraded,
    ]);
    expect(SessionStage.values, [
      SessionStage.persist,
      SessionStage.initialize,
      SessionStage.layout,
      SessionStage.prepareHome,
      SessionStage.apply,
      SessionStage.postApply,
      SessionStage.resume,
    ]);
    expect(
      const SessionGateDecision(allowed: false, reason: 'auth'),
      const SessionGateDecision(allowed: false, reason: 'auth'),
    );

    final resolved = _context.withPaths(_resolvedPaths);
    expect(resolved.scope, scope);
    expect(resolved.paths, _resolvedPaths);
    expect(resolved.crossMachine, isTrue);
    expect(resolved.providerId, 'provider');
    expect(resolved.credentialBasePath, '/credentials');
  });

  test('all five narrow capabilities can be faked independently', () async {
    final events = <String>[];
    final lifecycle = _FakeLifecycle(events);
    final layout = _FakeLayout(events);
    final home = _FakeHomePreparation(events, _plan(const []));
    final resume = _FakeResumeStrategy(events);
    final applier = _FakeApplier();
    final hook = _FakePostApplyHook(events, 'hook');

    expect(lifecycle, isA<AgentCapability>());
    expect(layout, isA<AgentCapability>());
    expect(home, isA<AgentCapability>());
    expect(resume, isA<AgentCapability>());
    expect(hook, isA<AgentCapability>());

    expect(
      (await lifecycle.ensurePersisted(_context)).phase,
      SessionPhase.persisted,
    );
    expect((await lifecycle.initialize(_context)).phase, SessionPhase.ready);
    expect(lifecycle.peekPhase(_context), SessionPhase.ready);
    expect(lifecycle.gateConnect(_context).allowed, isTrue);
    await lifecycle.finalize(_context);
    expect(
      layout.resolve(const SessionLayoutRequest(context: _context)),
      _resolvedPaths,
    );
    expect(
      layout.hookPaths(const SessionLayoutRequest(context: _context)),
      const SessionHookPaths(
        hooksDirectory: '/resolved/hooks',
        configPath: '/resolved/config/settings.json',
      ),
    );
    expect(
      home.prepare(
        const SessionHomePreparationRequest(
          context: _context,
          hookPaths: SessionHookPaths(hooksDirectory: '/session/hooks'),
        ),
      ),
      same(home.plan),
    );
    final postContext = PostApplyContext(
      applier: applier,
      context: _context,
      plan: home.plan,
    );
    await hook.run(postContext);
    expect(hook.received, same(postContext));
    expect(
      await resume.capture(const SessionCloseContext(context: _context)),
      const NativeSessionHandle('native-session'),
    );
    expect(events, [
      'persist',
      'initialize',
      'peek',
      'gate',
      'finalize',
      'layout',
      'hookPaths',
      'prepareHome',
      'postApply:hook',
      'capture',
    ]);
  });

  runSessionPipelineTests();
}

const _agentId = AgentId('fake');
const _scope = SessionScope(
  agentId: _agentId,
  workspaceId: 'workspace',
  sessionId: 'session',
  memberId: 'member',
);
const _paths = SessionPaths(
  basePath: '/session',
  configDirectory: '/session/config',
  homeRoot: '/session/home',
  hooksDirectory: '/session/hooks',
);
const _resolvedPaths = SessionPaths(
  basePath: '/session',
  configDirectory: '/resolved/config',
  homeRoot: '/resolved/home',
  hooksDirectory: '/resolved/hooks',
  configPath: '/resolved/config/settings.json',
);
const _context = SessionContext(
  scope: _scope,
  paths: _paths,
  crossMachine: true,
  providerId: 'provider',
  credentialBasePath: '/credentials',
);

SessionPipeline _pipeline(
  List<AgentCapability> capabilities, {
  SessionConfigPlanBuilder? builder,
}) => SessionPipeline(
  registry: _registry(capabilities),
  agentId: _agentId,
  configPlanBuilder: builder ?? _FakeSessionConfigPlanBuilder([], _basePlan()),
);

SessionPipelineRequest _request({PlanApplier? applier}) =>
    SessionPipelineRequest(
      context: _context,
      applier: applier ?? _FakeApplier(),
    );

AgentRegistry _registry(List<AgentCapability> capabilities) =>
    AgentRegistry.fromDefinitions([_Definition(capabilities)]);

ApplyPlan _basePlan() {
  final blob = PlanBlob.fromBytes([1]);
  return ApplyPlan(
    workRoot: _rooted('/config'),
    operations: [
      WriteBytes(
        id: 'base',
        path: _relative('base.bin'),
        blobDigest: blob.digest,
      ),
    ],
    blobs: [blob],
    preconditions: [PathExists(path: _relative('ready'))],
  );
}

ApplyPlan _plan(
  List<ConfigOperation> operations, [
  List<PlanBlob> blobs = const [],
]) => ApplyPlan(
  workRoot: _rooted('/config'),
  operations: operations,
  blobs: blobs,
);

RelativePath _relative(String spelled) =>
    RelativePath.parse(spelled, addressing: PathAddressing.posix);

RootedPath _rooted(String spelled) =>
    RootedPath.inPlane(spelled, addressing: PathAddressing.posix);

final class _Definition implements AgentDefinition {
  _Definition(this.capabilities);

  @override
  final List<AgentCapability> capabilities;

  @override
  AgentId get id => _agentId;

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake',
    flavorId: 'fake',
    supportedAgentVersions: const {'1'},
    supportedProtocols: const {},
    supportedTransports: const {},
    compatibleLaunches: const {},
    requiredPorts: const {},
    capabilities: const [],
    metadata: const AgentMetadata(
      displayName: 'Fake',
      icon: 'fake',
      usageCategory: 'test',
    ),
  );
}

final class _FakeLifecycle implements SessionLifecycle {
  _FakeLifecycle(
    this.events, {
    SessionResult? persistResult,
    SessionResult? initializeResult,
  }) : persistResult =
           persistResult ?? SessionResult(phase: SessionPhase.persisted),
       initializeResult = initializeResult ?? SessionResult();

  final List<String> events;
  final SessionResult persistResult;
  final SessionResult initializeResult;
  SessionPhase? initializeTarget;

  @override
  Future<SessionResult> ensurePersisted(SessionContext context) async {
    events.add('persist');
    return persistResult;
  }

  @override
  Future<SessionResult> initialize(
    SessionContext context, {
    SessionPhase targetPhase = SessionPhase.ready,
  }) async {
    events.add('initialize');
    initializeTarget = targetPhase;
    return initializeResult;
  }

  @override
  Future<void> finalize(SessionContext context) async {
    events.add('finalize');
  }

  @override
  SessionGateDecision gateConnect(SessionContext context) {
    events.add('gate');
    return const SessionGateDecision(allowed: true);
  }

  @override
  SessionPhase? peekPhase(SessionContext context) {
    events.add('peek');
    return SessionPhase.ready;
  }
}

final class _FakeLayout implements SessionLayout {
  _FakeLayout(this.events);

  final List<String> events;

  @override
  SessionPaths resolve(SessionLayoutRequest request) {
    events.add('layout');
    return _resolvedPaths;
  }

  @override
  SessionHookPaths hookPaths(SessionLayoutRequest request) {
    events.add('hookPaths');
    return const SessionHookPaths(
      hooksDirectory: '/resolved/hooks',
      configPath: '/resolved/config/settings.json',
    );
  }
}

final class _FakeHomePreparation implements SessionHomePreparation {
  _FakeHomePreparation(this.events, this.plan);

  final List<String> events;
  final ConfigPlan plan;

  @override
  ConfigPlan prepare(SessionHomePreparationRequest request) {
    events.add('prepareHome');
    return plan;
  }
}

final class _FakeResumeStrategy implements SessionResumeStrategy {
  _FakeResumeStrategy(this.events);

  final List<String> events;

  @override
  Future<NativeSessionHandle?> capture(SessionCloseContext context) async {
    events.add('capture');
    return const NativeSessionHandle('native-session');
  }
}

final class _FakePostApplyHook implements PostApplyHook {
  _FakePostApplyHook(this.events, this.name);

  final List<String> events;
  final String name;
  PostApplyContext? received;

  @override
  Future<void> run(PostApplyContext context) async {
    events.add('postApply:$name');
    received = context;
  }
}

final class _FakeSessionConfigPlanBuilder implements SessionConfigPlanBuilder {
  _FakeSessionConfigPlanBuilder(this.events, this.plan);

  final List<String> events;
  final ApplyPlan plan;

  @override
  ApplyPlan build(SessionContext context) {
    events.add('buildConfig');
    return plan;
  }
}

final class _FakeApplier implements PlanApplier {
  _FakeApplier({this.events, this.result});

  final List<String>? events;
  final ApplyResult? result;
  final List<ApplyPlan> plans = [];

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async {
    events?.add('apply');
    plans.add(plan);
    return result ?? ApplyResult(status: ApplyStatus.completed);
  }
}
