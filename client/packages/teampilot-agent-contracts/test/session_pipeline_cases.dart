part of 'session_contracts_test.dart';

void runSessionPipelineTests() {
  test('session pipeline rejects a context for another agent', () async {
    final events = <String>[];
    final applier = _FakeApplier();
    final pipeline = _pipeline([
      _FakeLifecycle(events),
      _FakeLayout(events),
      _FakeHomePreparation(events, _plan(const [])),
      _FakeResumeStrategy(events),
    ]);
    final otherContext = SessionContext(
      scope: const SessionScope(
        agentId: AgentId('other'),
        workspaceId: 'workspace',
        sessionId: 'session',
      ),
      paths: _paths,
      crossMachine: false,
    );
    final request = SessionPipelineRequest(
      context: otherContext,
      applier: applier,
    );

    await expectLater(
      pipeline.run(request),
      throwsA(
        isA<AgentConfigurationException>().having(
          (error) => error.message,
          'message',
          contains('session context belongs to other'),
        ),
      ),
    );
    await expectLater(
      pipeline.captureResume(SessionCloseContext(context: otherContext)),
      throwsA(isA<AgentConfigurationException>()),
    );
    expect(events, isEmpty);
    expect(applier.plans, isEmpty);
  });

  for (final missing in ['lifecycle', 'layout', 'home']) {
    test(
      'missing required $missing fails closed before side effects',
      () async {
        final events = <String>[];
        final builderEvents = <String>[];
        final applier = _FakeApplier();
        final capabilities = <AgentCapability>[
          if (missing != 'lifecycle') _FakeLifecycle(events),
          if (missing != 'layout') _FakeLayout(events),
          if (missing != 'home') _FakeHomePreparation(events, _plan(const [])),
          _FakePostApplyHook(events, 'unexpected'),
        ];
        final pipeline = _pipeline(
          capabilities,
          builder: _FakeSessionConfigPlanBuilder(builderEvents, _basePlan()),
        );

        await expectLater(
          pipeline.run(_request(applier: applier)),
          throwsA(
            isA<AgentConfigurationException>().having(
              (error) => error.message,
              'message',
              contains(missing),
            ),
          ),
        );
        expect(events, isEmpty);
        expect(builderEvents, isEmpty);
        expect(applier.plans, isEmpty);
      },
    );
  }

  test('blocked persist short-circuits every later stage', () async {
    final events = <String>[];
    final blocked = SessionResult(
      phase: SessionPhase.auth,
      warnings: const ['authentication required'],
      blocked: true,
    );
    final applier = _FakeApplier();
    final pipeline = _pipeline([
      _FakeLifecycle(events, persistResult: blocked),
      _FakeLayout(events),
      _FakeHomePreparation(events, _plan(const [])),
      _FakePostApplyHook(events, 'unexpected'),
    ]);

    final result = await pipeline.run(_request(applier: applier));

    expect(result, same(blocked));
    expect(events, ['persist']);
    expect(applier.plans, isEmpty);
  });

  test(
    'blocked initialize preserves earlier warnings and diagnostics',
    () async {
      final events = <String>[];
      const persistedDiagnostic = AgentDiagnostic(
        code: 'persist',
        message: 'persist',
      );
      const blockedDiagnostic = AgentDiagnostic(code: 'auth', message: 'auth');
      final applier = _FakeApplier();
      final pipeline = _pipeline([
        _FakeLifecycle(
          events,
          persistResult: SessionResult(
            phase: SessionPhase.persisted,
            warnings: const ['persist warning'],
            diagnostics: const [persistedDiagnostic],
          ),
          initializeResult: SessionResult(
            phase: SessionPhase.auth,
            warnings: const ['auth warning'],
            blocked: true,
            diagnostics: const [blockedDiagnostic],
          ),
        ),
        _FakeLayout(events),
        _FakeHomePreparation(events, _plan(const [])),
      ]);

      final result = await pipeline.run(_request(applier: applier));

      expect(events, ['persist', 'initialize']);
      expect(result.phase, SessionPhase.auth);
      expect(result.blocked, isTrue);
      expect(result.warnings, ['persist warning', 'auth warning']);
      expect(result.diagnostics, [persistedDiagnostic, blockedDiagnostic]);
      expect(applier.plans, isEmpty);
    },
  );

  test(
    'pipeline follows stages, merges home plan and shares one applier',
    () async {
      final events = <String>[];
      final homeBlob = PlanBlob.fromBytes([2]);
      final homePlan = _plan(
        [WriteText(id: 'home', path: 'home.txt', blobDigest: homeBlob.digest)],
        [homeBlob],
      );
      final firstHook = _FakePostApplyHook(events, 'first');
      final secondHook = _FakePostApplyHook(events, 'second');
      final resume = _FakeResumeStrategy(events);
      final applier = _FakeApplier(events: events);
      const persistedDiagnostic = AgentDiagnostic(
        code: 'persist',
        message: 'persist',
      );
      const initializedDiagnostic = AgentDiagnostic(
        code: 'init',
        message: 'init',
      );
      final pipeline = _pipeline([
        firstHook,
        _FakeLifecycle(
          events,
          persistResult: SessionResult(
            phase: SessionPhase.persisted,
            warnings: const ['persist warning'],
            diagnostics: const [persistedDiagnostic],
          ),
          initializeResult: SessionResult(
            warnings: const ['init warning'],
            diagnostics: const [initializedDiagnostic],
          ),
        ),
        _FakeLayout(events),
        _FakeHomePreparation(events, homePlan),
        secondHook,
        resume,
      ], builder: _FakeSessionConfigPlanBuilder(events, _basePlan()));

      final result = await pipeline.run(_request(applier: applier));

      expect(events, [
        'persist',
        'initialize',
        'layout',
        'hookPaths',
        'prepareHome',
        'buildConfig',
        'apply',
        'postApply:first',
        'postApply:second',
      ]);
      expect(result.phase, SessionPhase.ready);
      expect(result.blocked, isFalse);
      expect(result.warnings, ['persist warning', 'init warning']);
      expect(result.diagnostics, [persistedDiagnostic, initializedDiagnostic]);
      expect(firstHook.received, same(secondHook.received));
      expect(firstHook.received!.applier, same(applier));
      expect(firstHook.received!.context.paths, _resolvedPaths);
      final merged = firstHook.received!.plan as ApplyPlan;
      expect(merged.workRoot, '/config');
      expect(merged.pathStyle, PlanPathStyle.posix);
      expect(merged.operations.map((operation) => operation.id), [
        'base',
        'home',
      ]);
      expect(merged.blobs, hasLength(2));
      expect(merged.preconditions, const [PathExists(path: 'ready')]);
      expect(applier.plans, [same(merged)]);

      expect(
        await pipeline.captureResume(
          const SessionCloseContext(context: _context, reason: 'closed'),
        ),
        const NativeSessionHandle('native-session'),
      );
      expect(events.last, 'capture');
    },
  );

  test('apply recovery blocks post-apply hooks', () async {
    final events = <String>[];
    const diagnostic = AgentDiagnostic(
      code: 'apply_recovery',
      message: 'Recovery required',
    );
    final applier = _FakeApplier(
      events: events,
      result: ApplyResult(
        status: ApplyStatus.needsRecovery,
        diagnostics: const [diagnostic],
      ),
    );
    final pipeline = _pipeline([
      _FakeLifecycle(events),
      _FakeLayout(events),
      _FakeHomePreparation(events, _plan(const [])),
      _FakePostApplyHook(events, 'unexpected'),
    ], builder: _FakeSessionConfigPlanBuilder(events, _basePlan()));

    final result = await pipeline.run(_request(applier: applier));

    expect(result.phase, SessionPhase.degraded);
    expect(result.blocked, isTrue);
    expect(result.diagnostics, [diagnostic]);
    expect(events, [
      'persist',
      'initialize',
      'layout',
      'hookPaths',
      'prepareHome',
      'buildConfig',
      'apply',
    ]);
  });

  test('duplicate required capabilities fail closed', () async {
    final events = <String>[];
    final pipeline = _pipeline([
      _FakeLifecycle(events),
      _FakeLifecycle(events),
      _FakeLayout(events),
      _FakeHomePreparation(events, _plan(const [])),
    ]);

    await expectLater(
      pipeline.run(_request()),
      throwsA(isA<AgentConfigurationException>()),
    );
    expect(events, isEmpty);
  });

  test('session home plan must match the base plan envelope', () async {
    final events = <String>[];
    final home = ApplyPlan(
      workRoot: '/other',
      pathStyle: PlanPathStyle.posix,
      operations: const [],
    );
    final pipeline = _pipeline([
      _FakeLifecycle(events),
      _FakeLayout(events),
      _FakeHomePreparation(events, home),
    ], builder: _FakeSessionConfigPlanBuilder(events, _basePlan()));

    await expectLater(
      pipeline.run(_request()),
      throwsA(
        isA<PlanApplyException>().having(
          (error) => error.code,
          'code',
          'session_plan_mismatch',
        ),
      ),
    );
    expect(events.last, 'buildConfig');
    expect(events, isNot(contains('apply')));
  });
}
