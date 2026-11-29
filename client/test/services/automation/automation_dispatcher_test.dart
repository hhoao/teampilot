import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_open_status.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/repositories/automation_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/session/session_create_request.dart';
import 'package:teampilot/services/automation/automation_bus_gateway.dart';
import 'package:teampilot/services/automation/automation_dispatcher.dart';
import 'package:teampilot/services/automation/automation_prompt_delivery.dart';
import 'package:teampilot/services/automation/automation_schedule_calculator.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

import '../../support/in_memory_filesystem.dart';
import '../../support/post_frame_test_harness.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

class _FakeSessionRepository implements SessionRepository {
  _FakeSessionRepository(this.sessions);

  final List<AppSession> sessions;

  @override
  HomeStorage get storage => fakeHomeStorage();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<AppSession>> loadSessionsForWorkspace(String workspaceId) async {
    return sessions
        .where((s) => s.workspaceId == workspaceId)
        .toList(growable: false);
  }
}

class _RecordingBusGateway implements AutomationBusGateway {
  _RecordingBusGateway({
    this.events,
    this.deliveryOutcome = const AutomationDeliveryOutcome.delivered(),
  });

  final List<String>? events;
  final AutomationDeliveryOutcome deliveryOutcome;
  final deliverCalls = <(String sessionId, String memberId, String message)>[];
  final ensureCalls = <(String sessionId, String memberId)>[];

  @override
  Future<AutomationDeliveryOutcome> deliverUserCommandToMember(
    AppSession session,
    String memberId,
    String message,
  ) async {
    events?.add('deliver:${session.sessionId}');
    deliverCalls.add((session.sessionId, memberId, message));
    return deliveryOutcome;
  }

  @override
  Future<void> ensureMemberReady(String sessionId, String memberId) async {
    events?.add('ensure:$sessionId');
    ensureCalls.add((sessionId, memberId));
  }
}

Automation _scheduledMessageAutomation({
  required String sessionId,
  String workspaceId = 'ws1',
  String teamId = 'team-1',
}) {
  return Automation(
    id: 'auto-1',
    name: 'Reset',
    action: AutomationAction.scheduledMessage,
    workspaceId: workspaceId,
    isPersonal: false,
    teamId: teamId,
    sessionId: sessionId,
    message: '/clear',
    preset: AutomationSchedulePreset.hourly,
    minute: 0,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1,
    enabled: true,
    nextRunAtMs: 1,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

Automation _launchTitleAutomation({
  String name = 'Daily digest',
  String? sessionTitle,
  bool isPersonal = true,
  String? teamId,
}) {
  return Automation(
    id: 'launch-title',
    name: name,
    action: AutomationAction.launchPrompt,
    workspaceId: 'ws1',
    isPersonal: isPersonal,
    presetId: isPersonal ? 'preset-1' : null,
    teamId: isPersonal ? null : teamId,
    message: 'summarize inbox',
    sessionTitle: sessionTitle,
    preset: AutomationSchedulePreset.daily,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1,
    enabled: true,
    nextRunAtMs: 1,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  test('scheduledMessage delivers message when session is connected', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
    );
    final bus = _RecordingBusGateway();
    var openCalls = 0;

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (request) async {
        openCalls++;
        expect(request.session.sessionId, 'sess-1');
        return SessionOpenStatus.opened;
      },
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (id) => id == 'team-1' ? team : null,
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(
      _scheduledMessageAutomation(sessionId: 'sess-1'),
    );

    expect(openCalls, 1);
    expect(bus.ensureCalls, [('sess-1', 'team-lead')]);
    expect(bus.deliverCalls, [('sess-1', 'team-lead', '/clear')]);
    expect(result.run.status, AutomationRunStatus.completed);
    expect(result.automation.lastRunAtMs, 100);
    final runs = await repo.runsFor('ws1', automationId: 'auto-1');
    expect(runs, hasLength(1));
  });

  test('personal ACP seat skips the member-ready gate', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-acp',
      workspaceId: 'ws1',
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway();

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(
      _scheduledMessageAutomation(sessionId: 'sess-acp'),
    );

    expect(
      bus.ensureCalls,
      isEmpty,
      reason: 'the gateway activation owns ACP readiness',
    );
    expect(bus.deliverCalls, [('sess-acp', 'sess-acp', '/clear')]);
    expect(result.run.status, AutomationRunStatus.completed);
  });

  test('mixed non-lead ACP seat skips the member-ready gate', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-mixed-acp',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
      members: [
        SessionMemberBinding(
          rosterMemberId: 'builder-1',
          typeId: 'builder',
          taskId: 'task-builder-1',
          cli: AgentId('cursor'),
          protocol: AgentProtocol.acp,
        ),
      ],
    );
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [
        TeamMemberConfig(id: 'team-lead', name: 'Lead'),
        TeamMemberConfig(id: 'builder', name: 'Builder', replicas: 1),
      ],
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway();

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (_) => team,
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(
      Automation(
        id: 'launch-mixed-acp',
        name: 'Mixed ACP seat',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: false,
        teamId: 'team-1',
        targetMemberId: 'builder-1',
        sessionId: 'sess-mixed-acp',
        message: 'continue',
        reuseSession: true,
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );

    expect(
      bus.ensureCalls,
      isEmpty,
      reason: 'a deferred non-lead ACP seat has no runtime until activation',
    );
    expect(bus.deliverCalls, [('sess-mixed-acp', 'builder-1', 'continue')]);
    expect(result.run.status, AutomationRunStatus.completed);
  });

  test('existing session resolves a bound member instance', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-bound',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
      members: const [
        SessionMemberBinding(
          rosterMemberId: 'builder-1',
          typeId: 'builder',
          taskId: 'task-builder-1',
        ),
      ],
    );
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [
        TeamMemberConfig(id: 'team-lead', name: 'Lead'),
        TeamMemberConfig(id: 'builder', name: 'Builder', replicas: 1),
      ],
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway();
    TeamMemberConfig? openedMember;
    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (request) async {
        openedMember = request.member;
        return SessionOpenStatus.opened;
      },
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (_) => team,
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(
      Automation(
        id: 'launch-bound',
        name: 'Bound member',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: false,
        teamId: 'team-1',
        targetMemberId: 'builder-1',
        sessionId: 'sess-bound',
        message: 'continue',
        reuseSession: true,
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );

    expect(result.run.status, AutomationRunStatus.completed);
    expect(openedMember?.id, 'builder-1');
    expect(bus.deliverCalls, [('sess-bound', 'builder-1', 'continue')]);
  });

  test(
    'scheduledMessage wraps ensure+deliver in runDeliveryInFlight',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final session = AppSession(
        sessionId: 'sess-1',
        workspaceId: 'ws1',
        sessionTeam: 'team-1',
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
      );
      final events = <String>[];
      final bus = _RecordingBusGateway(events: events);

      final dispatcher = AutomationDispatcher(
        registry: AgentCatalog.instance,
        repository: repo,
        scheduleCalculator: AutomationScheduleCalculator(),
        sessionRepository: _FakeSessionRepository([session]),
        busGateway: bus,
        requestOpenSession: (_) async => SessionOpenStatus.opened,
        requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
        workspaceById: (_) => workspace,
        teamById: (id) => id == 'team-1' ? team : null,
        nowMs: () => 100,
        runDeliveryInFlight: <T>(sessionId, action) async {
          events.add('begin:$sessionId');
          try {
            return await action();
          } finally {
            events.add('end:$sessionId');
          }
        },
      );

      await dispatcher.dispatch(
        _scheduledMessageAutomation(sessionId: 'sess-1'),
      );

      expect(events, [
        'begin:sess-1',
        'ensure:sess-1',
        'deliver:sess-1',
        'end:sess-1',
      ]);
    },
  );

  test('scheduledMessage skips when session is missing', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final bus = _RecordingBusGateway();

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: bus,
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => null,
      teamById: (_) => null,
      nowMs: () => 50,
    );

    final result = await dispatcher.dispatch(
      _scheduledMessageAutomation(sessionId: 'missing'),
    );

    expect(result.run.status, AutomationRunStatus.skippedUnavailable);
    expect(result.run.error, 'session_not_found');
    expect(bus.deliverCalls, isEmpty);
  });

  test('scheduledMessage fails when member connect times out', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-2',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: _SlowBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      nowMs: () => 10,
      memberReadyTimeout: const Duration(milliseconds: 50),
    );

    final result = await dispatcher.dispatch(
      _scheduledMessageAutomation(sessionId: 'sess-2'),
    );

    expect(result.run.status, AutomationRunStatus.dispatchFailed);
    expect(result.run.error, 'member_not_ready');
  });

  test('dispatch increments runCount and disables at maxRunCount', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
    );
    final bus = _RecordingBusGateway();

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (id) => id == 'team-1' ? team : null,
      nowMs: () => 100,
    );

    final automation = _scheduledMessageAutomation(
      sessionId: 'sess-1',
    ).copyWith(maxRunCount: 1);
    final result = await dispatcher.dispatch(automation);

    expect(result.automation.runCount, 1);
    expect(result.automation.enabled, isFalse);
    expect(result.automation.nextRunAtMs, isNull);
  });

  test('launchPrompt with reuse binds session after first dispatch', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway();
    var createCalls = 0;
    String? createdSessionId;

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: bus,
      requestOpenSession: (request) async {
        expect(request.session.sessionId, createdSessionId);
        return SessionOpenStatus.opened;
      },
      requestCreateAndOpenSession: (request) async {
        createCalls++;
        createdSessionId = request.fixedSessionId;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      sessionById: (sessionId, workspaceId) {
        if (createdSessionId == null || sessionId != createdSessionId) {
          return null;
        }
        return AppSession(
          sessionId: sessionId,
          workspaceId: workspaceId,
          createdAt: 1,
        );
      },
      nowMs: () => 100,
    );

    final automation = Automation(
      id: 'launch-1',
      name: 'Daily prompt',
      action: AutomationAction.launchPrompt,
      workspaceId: 'ws1',
      isPersonal: true,
      presetId: 'preset-1',
      message: 'summarize inbox',
      reuseSession: true,
      preset: AutomationSchedulePreset.daily,
      hourMinute: '09:00',
      timezone: 'UTC',
      dtstartMs: 1,
      enabled: true,
      nextRunAtMs: 1,
      createdAtMs: 1,
      updatedAtMs: 1,
    );

    final result = await dispatcher.dispatch(automation);

    expect(createCalls, 1);
    expect(result.run.status, AutomationRunStatus.completed);
    expect(createdSessionId, isNotNull);
    expect(result.automation.sessionId, createdSessionId);
    final persisted = await repo.listForWorkspace('ws1');
    expect(persisted.single.sessionId, createdSessionId);
  });

  test(
    'launchPrompt passes automation working directory to session create',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      final bus = _RecordingBusGateway();
      String? capturedWorkingDirectory;

      final dispatcher = AutomationDispatcher(
        registry: AgentCatalog.instance,
        repository: repo,
        scheduleCalculator: AutomationScheduleCalculator(),
        sessionRepository: _FakeSessionRepository(const []),
        busGateway: bus,
        requestOpenSession: (_) async => SessionOpenStatus.opened,
        requestCreateAndOpenSession: (request) async {
          capturedWorkingDirectory = request.workingDirectory;
          return SessionOpenStatus.opened;
        },
        workspaceById: (_) => workspace,
        teamById: (_) => null,
        sessionById: (sessionId, workspaceId) => AppSession(
          sessionId: sessionId,
          workspaceId: workspaceId,
          createdAt: 1,
        ),
        nowMs: () => 100,
      );

      final automation = Automation(
        id: 'launch-3',
        name: 'Worktree prompt',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: true,
        presetId: 'preset-1',
        projectFolderPath: '/repo',
        workingDirectoryPath: '/repo/feature',
        message: 'run',
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      );

      await dispatcher.dispatch(automation);

      expect(capturedWorkingDirectory, '/repo/feature');
    },
  );

  test('launchPrompt with reuse reopens bound session on later runs', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'bound-sess',
      workspaceId: 'ws1',
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway();
    var createCalls = 0;
    var openCalls = 0;

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: bus,
      requestOpenSession: (request) async {
        openCalls++;
        expect(request.session.sessionId, 'bound-sess');
        expect(request.connectImmediately, isTrue);
        return SessionOpenStatus.opened;
      },
      requestCreateAndOpenSession: (_) async {
        createCalls++;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      nowMs: () => 200,
    );

    final automation = Automation(
      id: 'launch-2',
      name: 'Reuse',
      action: AutomationAction.launchPrompt,
      workspaceId: 'ws1',
      isPersonal: true,
      presetId: 'preset-1',
      sessionId: 'bound-sess',
      message: 'continue',
      reuseSession: true,
      preset: AutomationSchedulePreset.daily,
      hourMinute: '09:00',
      timezone: 'UTC',
      dtstartMs: 1,
      enabled: true,
      nextRunAtMs: 1,
      createdAtMs: 1,
      updatedAtMs: 1,
    );

    final result = await dispatcher.dispatch(automation);

    expect(createCalls, 0);
    expect(openCalls, 1);
    expect(result.run.status, AutomationRunStatus.completed);
    expect(result.automation.sessionId, 'bound-sess');
  });

  test(
    'personal launchPrompt passes the CLI ACP preference to the request',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      SessionCreateRequest? captured;

      Future<void> run(bool acpEnabled) async {
        captured = null;
        final dispatcher = AutomationDispatcher(
          registry: AgentCatalog.instance,
          repository: repo,
          scheduleCalculator: AutomationScheduleCalculator(),
          sessionRepository: _FakeSessionRepository(const []),
          busGateway: _RecordingBusGateway(),
          requestOpenSession: (_) async => SessionOpenStatus.opened,
          requestCreateAndOpenSession: (request) async {
            captured = request;
            return SessionOpenStatus.opened;
          },
          workspaceById: (_) => workspace,
          teamById: (_) => null,
          sessionById: (sessionId, workspaceId) => AppSession(
            sessionId: sessionId,
            workspaceId: workspaceId,
            createdAt: 1,
          ),
          acpDefaultFor: (_) => acpEnabled,
          nowMs: () => 100,
        );
        await dispatcher.dispatch(
          Automation(
            id: 'launch-acp',
            name: 'ACP launch',
            action: AutomationAction.launchPrompt,
            workspaceId: 'ws1',
            isPersonal: true,
            presetId: 'preset-1',
            message: 'run',
            preset: AutomationSchedulePreset.daily,
            hourMinute: '09:00',
            timezone: 'UTC',
            dtstartMs: 1,
            enabled: true,
            nextRunAtMs: 1,
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
        );
      }

      await run(true);
      expect(captured!.acp, isTrue);
      expect(captured!.acpPermission, LaunchSecurityPolicy.fullAccess);

      await run(false);
      expect(captured!.acp, isFalse);
    },
  );

  test(
    'personal launchPrompt resolves the ACP preference at dispatch time',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      SessionCreateRequest? captured;
      var enabled = true;

      final dispatcher = AutomationDispatcher(
        registry: AgentCatalog.instance,
        repository: repo,
        scheduleCalculator: AutomationScheduleCalculator(),
        sessionRepository: _FakeSessionRepository(const []),
        busGateway: _RecordingBusGateway(),
        requestOpenSession: (_) async => SessionOpenStatus.opened,
        requestCreateAndOpenSession: (request) async {
          captured = request;
          return SessionOpenStatus.opened;
        },
        workspaceById: (_) => workspace,
        teamById: (_) => null,
        sessionById: (sessionId, workspaceId) => AppSession(
          sessionId: sessionId,
          workspaceId: workspaceId,
          createdAt: 1,
        ),
        acpDefaultFor: (_) => enabled,
        nowMs: () => 100,
      );

      final automation = Automation(
        id: 'launch-live-acp',
        name: 'Live ACP launch',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: true,
        presetId: 'preset-1',
        message: 'run',
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      );

      await dispatcher.dispatch(automation);
      expect(captured!.acp, isTrue);

      enabled = false;
      await dispatcher.dispatch(automation);
      expect(captured!.acp, isFalse);
    },
  );

  test('team launchPrompt seeds member ACP from the same preference', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
    );
    SessionCreateRequest? captured;

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (request) async {
        captured = request;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (id) => id == 'team-1' ? team : null,
      sessionById: (sessionId, workspaceId) => AppSession(
        sessionId: sessionId,
        workspaceId: workspaceId,
        createdAt: 1,
      ),
      acpDefaultFor: (cli) => cli.value == 'codex',
      nowMs: () => 100,
    );

    await dispatcher.dispatch(
      Automation(
        id: 'launch-team-acp',
        name: 'Team ACP launch',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: false,
        teamId: 'team-1',
        targetMemberId: 'team-lead',
        message: 'run',
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );

    expect(captured!.acp, isFalse);
    expect(captured!.memberAcpSeed(const AgentId('claude')), isFalse);
    expect(captured!.memberAcpSeed(const AgentId('codex')), isTrue);
    expect(captured!.memberAcpSeed(const AgentId('cursor')), isFalse);
    expect(captured!.memberAcpSeed(const AgentId('opencode')), isFalse);
  });

  test(
    'failed delivery marks the run dispatchFailed with the reason',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final session = AppSession(
        sessionId: 'sess-1',
        workspaceId: 'ws1',
        sessionTeam: 'team-1',
        createdAt: 1,
      );
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
      );
      final bus = _RecordingBusGateway(
        deliveryOutcome: const AutomationDeliveryOutcome.failed(
          'acp_runtime_unavailable',
        ),
      );

      final dispatcher = AutomationDispatcher(
        registry: AgentCatalog.instance,
        repository: repo,
        scheduleCalculator: AutomationScheduleCalculator(),
        sessionRepository: _FakeSessionRepository([session]),
        busGateway: bus,
        requestOpenSession: (_) async => SessionOpenStatus.opened,
        requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
        workspaceById: (_) => workspace,
        teamById: (_) => team,
        nowMs: () => 100,
      );

      final result = await dispatcher.dispatch(
        _scheduledMessageAutomation(sessionId: 'sess-1'),
      );

      expect(result.run.status, AutomationRunStatus.dispatchFailed);
      expect(result.run.error, 'acp_runtime_unavailable');
      expect(result.run.sessionId, 'sess-1');
      final runs = await repo.runsFor('ws1', automationId: 'auto-1');
      expect(runs.single.status, AutomationRunStatus.dispatchFailed);
      // The schedule must still advance so a failed delivery cannot wedge the
      // scheduler.
      expect(result.automation.runCount, 1);
      expect(result.automation.lastRunAtMs, 100);
      expect(result.automation.nextRunAtMs, isNotNull);
    },
  );

  test('delivery failure still binds the created session for reuse', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final bus = _RecordingBusGateway(
      deliveryOutcome: const AutomationDeliveryOutcome.failed(
        'acp_prompt_rejected',
      ),
    );
    var createCalls = 0;
    String? createdSessionId;

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: bus,
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (request) async {
        createCalls++;
        createdSessionId = request.fixedSessionId;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      sessionById: (sessionId, workspaceId) {
        if (sessionId != createdSessionId) return null;
        return AppSession(
          sessionId: sessionId,
          workspaceId: workspaceId,
          createdAt: 1,
        );
      },
      acpDefaultFor: (_) => false,
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(
      Automation(
        id: 'launch-failed-delivery',
        name: 'Reuse after failure',
        action: AutomationAction.launchPrompt,
        workspaceId: 'ws1',
        isPersonal: true,
        presetId: 'preset-1',
        message: 'run',
        reuseSession: true,
        preset: AutomationSchedulePreset.daily,
        hourMinute: '09:00',
        timezone: 'UTC',
        dtstartMs: 1,
        enabled: true,
        nextRunAtMs: 1,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    );

    expect(createCalls, 1);
    expect(result.run.status, AutomationRunStatus.dispatchFailed);
    expect(result.run.error, 'acp_prompt_rejected');
    expect(createdSessionId, isNotNull);
    expect(result.automation.sessionId, createdSessionId);
    final persisted = await repo.listForWorkspace('ws1');
    expect(persisted.single.sessionId, createdSessionId);
  });

  test('rejects runCommand automations', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => null,
      teamById: (_) => null,
      nowMs: () => 100,
    );
    final automation = Automation(
      id: 'a1',
      name: 'nightly',
      action: AutomationAction.runCommand,
      workspaceId: 'ws1',
      command: 'echo hi',
      message: '',
      preset: AutomationSchedulePreset.daily,
      hourMinute: '02:00',
      timezone: 'Asia/Shanghai',
      dtstartMs: 0,
      createdAtMs: 0,
      updatedAtMs: 0,
    );
    await expectLater(
      () => dispatcher.dispatch(automation),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('launchPrompt names a new session from the automation name', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    SessionCreateRequest? captured;
    final renames = <(String, String)>[];

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (request) async {
        captured = request;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      sessionById: (sessionId, workspaceId) => AppSession(
        sessionId: sessionId,
        workspaceId: workspaceId,
        createdAt: 1,
      ),
      applySessionTitle: (sessionId, title) async {
        renames.add((sessionId, title));
      },
      nowMs: () => 100,
    );

    await dispatcher.dispatch(_launchTitleAutomation());

    expect(captured!.emptyDisplayTitleFallback, 'Daily digest');
    expect(renames, [(captured!.fixedSessionId!, 'Daily digest')]);
  });

  test('launchPrompt prefers the custom session title', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    SessionCreateRequest? captured;
    final renames = <(String, String)>[];

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (request) async {
        captured = request;
        return SessionOpenStatus.opened;
      },
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      sessionById: (sessionId, workspaceId) => AppSession(
        sessionId: sessionId,
        workspaceId: workspaceId,
        createdAt: 1,
      ),
      applySessionTitle: (sessionId, title) async {
        renames.add((sessionId, title));
      },
      nowMs: () => 100,
    );

    await dispatcher.dispatch(
      _launchTitleAutomation(sessionTitle: '  Inbox digest  '),
    );

    expect(captured!.emptyDisplayTitleFallback, 'Inbox digest');
    expect(renames, [(captured!.fixedSessionId!, 'Inbox digest')]);
  });

  test(
    'team launchPrompt passes the resolved title to session create',
    () async {
      final layout = WorkspaceLayout(
        teampilotRoot: testHomeStorage.paths.basePath,
        fs: testHomeStorage.fs,
      );
      final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
      final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
      final team = TeamProfile(
        id: 'team-1',
        name: 'Team',
        members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
      );
      SessionCreateRequest? captured;

      final dispatcher = AutomationDispatcher(
        registry: AgentCatalog.instance,
        repository: repo,
        scheduleCalculator: AutomationScheduleCalculator(),
        sessionRepository: _FakeSessionRepository(const []),
        busGateway: _RecordingBusGateway(),
        requestOpenSession: (_) async => SessionOpenStatus.opened,
        requestCreateAndOpenSession: (request) async {
          captured = request;
          return SessionOpenStatus.opened;
        },
        workspaceById: (_) => workspace,
        teamById: (id) => id == 'team-1' ? team : null,
        sessionById: (sessionId, workspaceId) => AppSession(
          sessionId: sessionId,
          workspaceId: workspaceId,
          sessionTeam: 'team-1',
          createdAt: 1,
        ),
        applySessionTitle: (_, __) async {},
        nowMs: () => 100,
      );

      await dispatcher.dispatch(
        _launchTitleAutomation(
          sessionTitle: 'Inbox digest',
          isPersonal: false,
          teamId: 'team-1',
        ),
      );

      expect(captured!.emptyDisplayTitleFallback, 'Inbox digest');
    },
  );

  test('scheduledMessage never applies a session title', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final session = AppSession(
      sessionId: 'sess-1',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
    );
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
    );
    final renames = <(String, String)>[];

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository([session]),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (id) => id == 'team-1' ? team : null,
      applySessionTitle: (sessionId, title) async {
        renames.add((sessionId, title));
      },
      nowMs: () => 100,
    );

    await dispatcher.dispatch(_scheduledMessageAutomation(sessionId: 'sess-1'));

    expect(renames, isEmpty);
  });

  test('session title failure does not fail the run', () async {
    final layout = WorkspaceLayout(
      teampilotRoot: testHomeStorage.paths.basePath,
      fs: testHomeStorage.fs,
    );
    final repo = AutomationRepository(fs: testHomeStorage.fs, layout: layout);
    final workspace = Workspace(workspaceId: 'ws1', createdAt: 1);

    final dispatcher = AutomationDispatcher(
      registry: AgentCatalog.instance,
      repository: repo,
      scheduleCalculator: AutomationScheduleCalculator(),
      sessionRepository: _FakeSessionRepository(const []),
      busGateway: _RecordingBusGateway(),
      requestOpenSession: (_) async => SessionOpenStatus.opened,
      requestCreateAndOpenSession: (_) async => SessionOpenStatus.opened,
      workspaceById: (_) => workspace,
      teamById: (_) => null,
      sessionById: (sessionId, workspaceId) => AppSession(
        sessionId: sessionId,
        workspaceId: workspaceId,
        createdAt: 1,
      ),
      applySessionTitle: (_, __) async => throw StateError('rename failed'),
      nowMs: () => 100,
    );

    final result = await dispatcher.dispatch(_launchTitleAutomation());

    expect(result.run.status, AutomationRunStatus.completed);
  });
}

class _SlowBusGateway implements AutomationBusGateway {
  @override
  Future<AutomationDeliveryOutcome> deliverUserCommandToMember(
    AppSession session,
    String memberId,
    String message,
  ) async => const AutomationDeliveryOutcome.delivered();

  @override
  Future<void> ensureMemberReady(String sessionId, String memberId) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}
