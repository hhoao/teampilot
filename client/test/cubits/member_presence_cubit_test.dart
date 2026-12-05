import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/session_connect_request.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/member_presence.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/runtime/member_presence_service.dart';
import 'package:teampilot/services/chat/team_bus/bus_user_line_capture.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';
import 'package:teampilot/services/workbench/workbench_shell_actions.dart';
import 'package:teampilot_common/agent_id.dart';

import '../support/post_frame_test_harness.dart';
import '../support/in_memory_filesystem.dart';
import 'package:teampilot/services/chat/launch/connect/launch_command_builder.dart';

class _FakeTerminalSession extends TerminalSession {
  _FakeTerminalSession({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        fs: InMemoryFilesystem(),
      );

  var _running = false;

  @override
  bool get isRunning => _running;

  @override
  void connect({
    required String workingDirectory,
    TuiLaunchCommand? launchCommand,
    Map<String, String>? extraEnvironment,
    void Function()? onProcessStarted,
    void Function(String message)? onProcessFailed,
    void Function()? onProcessExited,
    void Function(String line)? onFirstUserLineSubmitted,
    void Function(String line)? onEveryUserLineSubmitted,
    BusUserInputRouting? busUserInputRouting,
    String? executableOverride,
    TerminalObservationAttach? observation,
  }) {
    _running = true;
    onProcessStarted?.call();
  }

  @override
  void disconnect() {
    _running = false;
  }

  @override
  void dispose() {
    _running = false;
  }
}

class _DelayedPresenceService extends MemberPresenceService {
  _DelayedPresenceService(this.result)
    : super(executionCapabilities: AgentCatalog.instance.executionCapabilities);

  static const _delay = Duration(milliseconds: 80);

  final Map<String, MemberPresence> result;
  var computeCalls = 0;

  @override
  Future<Map<String, MemberPresence>> compute({
    required AgentId teamCli,
    required List<TeamMemberConfig> members,
    required String cliTeamName,
    required String? memberToolConfigDir,
    required Map<String, TerminalSession> shells,
    PresenceSessionContext? session,
  }) async {
    computeCalls++;
    await Future<void>.delayed(_delay);
    return result;
  }
}

class _TrackingPresenceService extends MemberPresenceService {
  _TrackingPresenceService()
    : super(executionCapabilities: AgentCatalog.instance.executionCapabilities);

  var computeCalls = 0;
  List<TeamMemberConfig>? lastMembers;

  @override
  Future<Map<String, MemberPresence>> compute({
    required AgentId teamCli,
    required List<TeamMemberConfig> members,
    required String cliTeamName,
    required String? memberToolConfigDir,
    required Map<String, TerminalSession> shells,
    PresenceSessionContext? session,
  }) async {
    computeCalls++;
    lastMembers = members;
    return {
      for (final m in members)
        m.id: const MemberPresence(
          connection: MemberConnection.connected,
          availability: MemberAvailability.idle,
        ),
    };
  }
}

/// Reflects the shells the tick computed with: a member is connected only when
/// the target supplied a matching shell — so a stale target (another
/// workspace's session) reads as offline instead of silently succeeding.
class _ShellAwarePresenceService extends MemberPresenceService {
  _ShellAwarePresenceService()
    : super(executionCapabilities: AgentCatalog.instance.executionCapabilities);

  var computeCalls = 0;
  List<TeamMemberConfig>? lastMembers;
  Map<String, TerminalSession>? lastShells;

  @override
  Future<Map<String, MemberPresence>> compute({
    required AgentId teamCli,
    required List<TeamMemberConfig> members,
    required String cliTeamName,
    required String? memberToolConfigDir,
    required Map<String, TerminalSession> shells,
    PresenceSessionContext? session,
  }) async {
    computeCalls++;
    lastMembers = members;
    lastShells = shells;
    return {
      for (final m in members)
        m.id: MemberPresence(
          connection: shells.containsKey(m.id)
              ? MemberConnection.connected
              : MemberConnection.offline,
        ),
    };
  }
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  group('MemberPresenceCubit polling', () {
    test('does not poll until UI is attached', () async {
      final service = _DelayedPresenceService(const {});
      final harness = PostFrameTestHarness();
      final cubit = MemberPresenceCubit(
        storage: fakeHomeStorage(),
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        memberPresenceService: service,
      );
      addTearDown(cubit.close);

      const team = TeamProfile(
        id: 'team-a',
        name: 'A',
        members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
      );
      cubit.syncPresenceTeam(team);
      await harness.flush();
      expect(service.computeCalls, 0);
    });

    test('detach invalidates in-flight tick', () {
      fakeAsync((async) {
        final service = _DelayedPresenceService({
          'm-lead': const MemberPresence(
            connection: MemberConnection.connected,
            availability: MemberAvailability.working,
          ),
        });
        final harness = PostFrameTestHarness();
        final presenceCubit = MemberPresenceCubit(
          storage: fakeHomeStorage(),
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          memberPresenceService: service,
        );
        final chatCubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          storage: fakeHomeStorage(),
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          postFrameScheduler: harness.scheduler,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
        );
        chatCubit.bindPresenceCubit(presenceCubit);

        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );

        unawaited(chatCubit.connectWorkspaceSession(TeamSessionConnect(team)));
        async.flushMicrotasks();
        unawaited(harness.flush());
        async.flushMicrotasks();

        presenceCubit.attachPresenceUi();
        presenceCubit.syncPresenceTeam(team);
        async.flushMicrotasks();
        unawaited(harness.flush());
        async.flushMicrotasks();

        presenceCubit.detachPresenceUi();
        expect(presenceCubit.state.presence, isEmpty);

        presenceCubit.tickFromIdleWatch();
        async.elapse(const Duration(milliseconds: 200));
        async.flushMicrotasks();
        expect(presenceCubit.state.presence, isEmpty);

        unawaited(chatCubit.close());
        unawaited(presenceCubit.close());
      });
    });

    // ── workspace switch: overlapping panel attach/detach must not drop UI ──

    test(
      'survives workspace switch: new panel attaches before old panel detaches',
      () {
        fakeAsync((async) {
          final service = _DelayedPresenceService({
            'm-lead': const MemberPresence(
              connection: MemberConnection.connected,
              availability: MemberAvailability.working,
            ),
          });
          final cubit = MemberPresenceCubit(
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            memberPresenceService: service,
          );
          addTearDown(() async {
            await cubit.close();
          });

          const team = TeamProfile(
            id: 'team-a',
            name: 'A',
            members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
          );

          final shell = _FakeTerminalSession(executable: 'test');
          PresenceTarget target() => PresenceTarget(
            cliTeamName: 'team-a-1',
            memberToolConfigDir: '/tmp/cfg',
            shells: {'m-lead': shell},
          );

          void pumpFrame() {
            SchedulerBinding.instance.handleBeginFrame(Duration.zero);
            SchedulerBinding.instance.handleDrawFrame();
          }

          // Two RightToolsPanel instances (one per workspace page) share the single
          // global cubit. Each panel owns its attach/detach.
          final panelA = Object();
          final panelB = Object();

          // Workspace A page mounted → polling starts, presence populated.
          cubit.attachPresenceUi(panelA);
          cubit.syncPresenceTeam(team);
          cubit.updateTarget(target());
          pumpFrame();
          async.elapse(const Duration(milliseconds: 100));
          async.flushMicrotasks();
          pumpFrame();
          expect(
            cubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );
          final callsAfterA = service.computeCalls;

          // Switch to workspace B. Flutter inflates workspace B's panel (attach)
          // during the build, then finalizeTree disposes workspace A's panel
          // (detach) AFTER. The cubit must stay attached throughout.
          cubit.attachPresenceUi(panelB);
          cubit.updateTarget(target());
          cubit.detachPresenceUi(panelA);

          // Presence must NOT be cleared by the late detach.
          expect(
            cubit.state.presence,
            isNotEmpty,
            reason: 'workspace switch must not drop member presence to offline',
          );

          // Polling must keep running for the still-mounted workspace B panel.
          pumpFrame();
          cubit.tickFromIdleWatch();
          async.elapse(const Duration(milliseconds: 100));
          async.flushMicrotasks();
          pumpFrame();
          expect(
            service.computeCalls,
            greaterThan(callsAfterA),
            reason: 'polling must keep running after a workspace switch',
          );
          expect(
            cubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );
        });
      },
    );

    // ── workspace round-trip: the presence target must be re-pushed for the
    // re-activated workspace's session, or its members read as offline ──

    test(
      're-activating a workspace re-pushes the presence target for its session',
      () {
        fakeAsync((async) {
          final service = _ShellAwarePresenceService();
          final harness = PostFrameTestHarness();
          final presenceCubit = MemberPresenceCubit(
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            memberPresenceService: service,
          );
          final chatCubit = ChatCubit(
            cliToolRegistry: AgentCatalog.instance,
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            executableResolver: () => 'true',
            automationRepository: testAutomationRepository(),
            postFrameScheduler: harness.scheduler,
            terminalSessionFactory:
                ({required String executable, int scrollbackLines = 10000}) =>
                    _FakeTerminalSession(executable: executable),
          );
          addTearDown(() async {
            await chatCubit.close();
            await presenceCubit.close();
          });
          chatCubit.bindPresenceCubit(presenceCubit);

          // Real bar + bridge so activeTab resolves per workspace scope.
          final workbench = WorkbenchCubit();
          addTearDown(workbench.close);
          final bridge = WorkbenchChatBridge(
            workbench: workbench,
            chat: chatCubit,
          );
          workbench.port = bridge;
          chatCubit.workbenchPort = bridge;

          const team = TeamProfile(
            id: 'team-a',
            name: 'A',
            members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
          );

          void pumpFrame() {
            SchedulerBinding.instance.handleBeginFrame(Duration.zero);
            SchedulerBinding.instance.handleDrawFrame();
          }

          // Workspace A: mixed team session tab with a live member shell.
          chatCubit.setActiveWorkspace('A');
          final tabA = ChatTab(
            info: ChatTabInfo(id: 'a1', title: 'a1', subtitle: ''),
            cliTeamName: 'a1',
          );
          tabA.attachShell('m-lead', _FakeTerminalSession(executable: 'a'));
          chatCubit.tabStore.registerSession(tabA);
          bridge.onSessionTabOpened('A', 'a1');

          // Workspace B: personal session tab with its own shell.
          chatCubit.setActiveWorkspace('B');
          final tabB = ChatTab(
            info: ChatTabInfo(id: 'b1', title: 'b1', subtitle: ''),
            cliTeamName: 'b1',
          );
          tabB.attachShell('b-lead', _FakeTerminalSession(executable: 'b'));
          chatCubit.tabStore.registerSession(tabB);
          bridge.onSessionTabOpened('B', 'b1');

          presenceCubit.attachPresenceUi();
          presenceCubit.syncPresenceTeam(team);

          // Activate A → the presence target is A's team session.
          chatCubit.activateWorkspaceTab(
            workspaceTabKey: 'A',
            scopeSessionsToSelectedTeam: false,
          );
          pumpFrame();
          async.elapse(const Duration(milliseconds: 80));
          async.flushMicrotasks();
          pumpFrame();
          expect(service.lastShells?.keys, ['m-lead']);
          expect(
            presenceCubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );

          // Switch to B and connect B's session — connect pushes B's tab as
          // the presence target, exactly like finishSessionConnect does.
          chatCubit.activateWorkspaceTab(
            workspaceTabKey: 'B',
            scopeSessionsToSelectedTeam: false,
          );
          chatCubit.onTabRunningChanged();
          pumpFrame();
          async.elapse(const Duration(milliseconds: 80));
          async.flushMicrotasks();
          pumpFrame();
          expect(service.lastShells?.keys, [
            'b-lead',
          ], reason: 'B connect must repoint the target to B\'s session');

          // Switch BACK to A: the target must be re-pushed for A's session,
          // otherwise ticks compute A's roster against B's shells and every
          // A member reads offline (the reported bug).
          chatCubit.activateWorkspaceTab(
            workspaceTabKey: 'A',
            scopeSessionsToSelectedTeam: false,
          );
          pumpFrame();
          async.elapse(const Duration(milliseconds: 80));
          async.flushMicrotasks();
          pumpFrame();

          expect(service.lastShells?.keys, ['m-lead']);
          expect(
            presenceCubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );
        });
      },
    );

    // Same workspace, two sessions: chatting in simple mode then switching to
    // the team tab must re-point presence at the team shells. Otherwise ticks
    // keep the simple session's shells (keyed by session id, not roster ids)
    // and every team member reads 未连接.
    test(
      'switching from a simple session back to a team session re-pushes shells',
      () {
        fakeAsync((async) {
          final service = _ShellAwarePresenceService();
          final harness = PostFrameTestHarness();
          final presenceCubit = MemberPresenceCubit(
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            memberPresenceService: service,
          );
          final chatCubit = ChatCubit(
            cliToolRegistry: AgentCatalog.instance,
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            executableResolver: () => 'true',
            automationRepository: testAutomationRepository(),
            postFrameScheduler: harness.scheduler,
            terminalSessionFactory:
                ({required String executable, int scrollbackLines = 10000}) =>
                    _FakeTerminalSession(executable: executable),
          );
          addTearDown(() async {
            await chatCubit.close();
            await presenceCubit.close();
          });
          chatCubit.bindPresenceCubit(presenceCubit);

          final workbench = WorkbenchCubit();
          addTearDown(workbench.close);
          final bridge = WorkbenchChatBridge(
            workbench: workbench,
            chat: chatCubit,
          );
          workbench.port = bridge;
          chatCubit.workbenchPort = bridge;

          const team = TeamProfile(
            id: 'team-a',
            name: 'A',
            members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
          );
          const workspaceId = 'ws';

          void pumpFrame() {
            SchedulerBinding.instance.handleBeginFrame(Duration.zero);
            SchedulerBinding.instance.handleDrawFrame();
          }

          void flushPresence() {
            pumpFrame();
            async.elapse(const Duration(milliseconds: 80));
            async.flushMicrotasks();
            pumpFrame();
          }

          chatCubit.setActiveWorkspace(workspaceId);
          chatCubit.activeTeam = team;

          final teamTab = ChatTab(
            info: const ChatTabInfo(
              id: 'team-sess',
              title: 'team',
              subtitle: '',
            ),
            cliTeamName: 'team-1',
          );
          teamTab.persistedSession = AppSession(
            sessionId: 'team-sess',
            workspaceId: workspaceId,
            sessionTeam: team.id,
            createdAt: 0,
          );
          teamTab.attachShell('m-lead', _FakeTerminalSession(executable: 't'));
          chatCubit.tabStore.registerSession(teamTab);
          bridge.onSessionTabOpened(workspaceId, 'team-sess');

          final simpleTab = ChatTab(
            info: const ChatTabInfo(
              id: 'simple-sess',
              title: 'simple',
              subtitle: '',
            ),
            cliTeamName: 'simple-1',
          );
          simpleTab.persistedSession = AppSession(
            sessionId: 'simple-sess',
            workspaceId: workspaceId,
            createdAt: 0,
          );
          simpleTab.attachShell(
            'simple-sess',
            _FakeTerminalSession(executable: 's'),
          );
          chatCubit.tabStore.registerSession(simpleTab);
          bridge.onSessionTabOpened(workspaceId, 'simple-sess');

          presenceCubit.attachPresenceUi();
          presenceCubit.syncPresenceTeam(team);

          WorkbenchShellActions.selectResolved(
            workbench: workbench,
            chat: chatCubit,
            workspaceId: workspaceId,
            tabScopeId: workspaceId,
            tab: WorkbenchTabId.session('team-sess'),
          );
          flushPresence();
          expect(service.lastShells?.keys, ['m-lead']);
          expect(
            presenceCubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );

          // Chat in the simple session: connect/running change pushes the
          // now-active simple tab (shells keyed by session id, not roster).
          WorkbenchShellActions.selectResolved(
            workbench: workbench,
            chat: chatCubit,
            workspaceId: workspaceId,
            tabScopeId: workspaceId,
            tab: WorkbenchTabId.session('simple-sess'),
          );
          chatCubit.onTabRunningChanged();
          flushPresence();

          // Switch back to the team session via the workbench tab bar.
          WorkbenchShellActions.selectResolved(
            workbench: workbench,
            chat: chatCubit,
            workspaceId: workspaceId,
            tabScopeId: workspaceId,
            tab: WorkbenchTabId.session('team-sess'),
          );
          flushPresence();

          expect(
            service.lastShells?.keys,
            ['m-lead'],
            reason:
                'team tab select must re-point presence at the team session '
                'shells, not keep the simple session',
          );
          expect(
            presenceCubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );
        });
      },
    );

    // ── hysteresis: keep last-known presence on transient ineligibility ──

    test(
      'keeps presence when updateTarget(null), resumes when target restored',
      () {
        fakeAsync((async) {
          final service = _DelayedPresenceService({
            'm-lead': const MemberPresence(
              connection: MemberConnection.connected,
              availability: MemberAvailability.working,
            ),
          });
          final cubit = MemberPresenceCubit(
            storage: fakeHomeStorage(),
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            memberPresenceService: service,
          );
          addTearDown(() async {
            await cubit.close();
          });

          const team = TeamProfile(
            id: 'team-a',
            name: 'A',
            members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
          );

          cubit.attachPresenceUi();
          cubit.syncPresenceTeam(team);

          final shell = _FakeTerminalSession(executable: 'test');
          cubit.updateTarget(
            PresenceTarget(
              cliTeamName: 'team-a-1',
              memberToolConfigDir: '/tmp/cfg',
              shells: {'m-lead': shell},
            ),
          );

          // Manually run a frame to process post-frame callbacks from
          // _schedulePresencePollingRestart. SchedulerBinding won't auto-fire
          // frames in fakeAsync.
          void pumpFrame() {
            SchedulerBinding.instance.handleBeginFrame(Duration.zero);
            SchedulerBinding.instance.handleDrawFrame();
          }

          pumpFrame();
          // Advance past the 80ms service delay so compute completes.
          async.elapse(const Duration(milliseconds: 100));
          async.flushMicrotasks();
          // Process post-frame callback that _emitMemberPresence scheduled.
          pumpFrame();

          expect(service.computeCalls, greaterThan(0));
          expect(
            cubit.state.presence['m-lead']?.connection,
            MemberConnection.connected,
          );
          final callsAfterFirstPoll = service.computeCalls;

          // Transient ineligibility: null target should NOT clear presence.
          cubit.updateTarget(null);
          pumpFrame();
          cubit.tickFromIdleWatch();
          async.elapse(const Duration(milliseconds: 50));
          async.flushMicrotasks();

          expect(service.computeCalls, callsAfterFirstPoll); // no new polls
          expect(
            cubit.state.presence,
            isNotEmpty,
          ); // presence KEPT (not cleared)

          // Restore target → polling resumes.
          cubit.updateTarget(
            PresenceTarget(
              cliTeamName: 'team-a-1',
              memberToolConfigDir: '/tmp/cfg',
              shells: {'m-lead': shell},
            ),
          );
          pumpFrame();
          async.elapse(const Duration(milliseconds: 100));
          async.flushMicrotasks();
          pumpFrame();

          expect(service.computeCalls, greaterThan(callsAfterFirstPoll));
          expect(cubit.state.presence, isNotEmpty);
        });
      },
    );

    test('stopPresencePolling clears presence', () {
      fakeAsync((async) {
        final service = _DelayedPresenceService({
          'm-lead': const MemberPresence(
            connection: MemberConnection.connected,
            availability: MemberAvailability.working,
          ),
        });
        final cubit = MemberPresenceCubit(
          storage: fakeHomeStorage(),
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          memberPresenceService: service,
        );
        addTearDown(() async {
          await cubit.close();
        });

        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );

        cubit.attachPresenceUi();
        cubit.syncPresenceTeam(team);

        final shell = _FakeTerminalSession(executable: 'test');
        cubit.updateTarget(
          PresenceTarget(
            cliTeamName: 'team-a-1',
            memberToolConfigDir: '/tmp/cfg',
            shells: {'m-lead': shell},
          ),
        );

        // stopPresencePolling synchronously clears state.
        cubit.stopPresencePolling();
        expect(cubit.state.presence, isEmpty);
      });
    });

    test('detachPresenceUi clears presence', () {
      fakeAsync((async) {
        final service = _DelayedPresenceService({
          'm-lead': const MemberPresence(
            connection: MemberConnection.connected,
            availability: MemberAvailability.working,
          ),
        });
        final cubit = MemberPresenceCubit(
          storage: fakeHomeStorage(),
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          memberPresenceService: service,
        );
        addTearDown(() async {
          await cubit.close();
        });

        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );

        cubit.attachPresenceUi();
        cubit.syncPresenceTeam(team);

        final shell = _FakeTerminalSession(executable: 'test');
        cubit.updateTarget(
          PresenceTarget(
            cliTeamName: 'team-a-1',
            memberToolConfigDir: '/tmp/cfg',
            shells: {'m-lead': shell},
          ),
        );

        // detachPresenceUi synchronously clears state.
        cubit.detachPresenceUi();
        expect(cubit.state.presence, isEmpty);
      });
    });

    test('selectTab to tab without shells stops polling', () async {
      fakeAsync((async) {
        void pumpFrame() {
          SchedulerBinding.instance.handleBeginFrame(Duration.zero);
          SchedulerBinding.instance.handleDrawFrame();
        }

        final service = _DelayedPresenceService(const {});
        final harness = PostFrameTestHarness();
        final tmp = Directory.systemTemp.createTempSync('presence_tabs_');
        // One shared storage: the repo's writes must be visible to the chat
        // cubit's data store (separate fakeHomeStorage() calls would create
        // separate in-memory filesystems).
        final storage = fakeHomeStorage();
        final repo = SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: tmp.path,
          storage: storage,
        );
        final presenceCubit = MemberPresenceCubit(
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          storage: storage,
          memberPresenceService: service,
        );
        final chatCubit = ChatCubit(
          cliToolRegistry: AgentCatalog.instance,
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          executableResolver: () => 'true',
          automationRepository: testAutomationRepository(),
          storage: storage,
          postFrameScheduler: harness.scheduler,
          sessionRepository: repo,
          terminalSessionFactory:
              ({required String executable, int scrollbackLines = 10000}) =>
                  _FakeTerminalSession(executable: executable),
        );
        chatCubit.bindPresenceCubit(presenceCubit);

        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );

        // Hydrate the chat state and pin the active workspace bucket BEFORE
        // connecting: materializeTeamSession resolves the target workspace from
        // them, and without a workspace the team connect fails with "Open a
        // workspace before starting a team session" and no team tab (and so no
        // presence target) exists. With the shared in-memory storage this
        // flow really completes under fakeAsync.
        unawaited(
          repo.createWorkspace([WorkspaceFolder(path: '/tmp')]).then((
            workspace,
          ) async {
            await chatCubit.loadWorkspaceData(repo);
            chatCubit.setActiveWorkspace(workspace.workspaceId);

            unawaited(
              chatCubit.connectWorkspaceSession(TeamSessionConnect(team)),
            );
            async.flushMicrotasks();
            unawaited(harness.flush());
            async.flushMicrotasks();

            final localSession = (await repo.createSession(
              workspace.workspaceId,
            )).session;
            await chatCubit.requestOpenSession(
              SessionOpenRequest(
                session: localSession,
                connectImmediately: false,
              ),
            );
            async.flushMicrotasks();
            unawaited(harness.flush());
            async.flushMicrotasks();

            presenceCubit.attachPresenceUi();
            presenceCubit.syncPresenceTeam(team);
            // The target push is the bar's/UI's job in production (it fires
            // on tab-running changes); mirror that here so polling starts
            // against the active team tab.
            chatCubit.pushPresenceTarget();
            // Presence restarts ride SchedulerBinding post-frame callbacks;
            // fakeAsync never fires frames on its own, so pump one to run the
            // restart (compute starts synchronously inside the tick).
            pumpFrame();

            expect(service.computeCalls, greaterThan(0));
            final callsWithTeamTab = service.computeCalls;

            final tab1 = chatCubit.tabStore.openTabs.toList()[1];
            // Tab selection is the bar's job: feed + activate the shell-less
            // tab in the bar so the active-tab resolution follows it.
            final workbench = WorkbenchCubit();
            addTearDown(workbench.close);
            final bridge = WorkbenchChatBridge(
              workbench: workbench,
              chat: chatCubit,
            );
            workbench.port = bridge;
            chatCubit.workbenchPort = bridge;
            chatCubit.setActiveWorkspace(tab1.workspaceId);
            bridge.onSessionTabOpened(tab1.workspaceId, tab1.info.id);
            chatCubit.pushPresenceTarget();
            async.flushMicrotasks();
            unawaited(harness.flush());
            async.flushMicrotasks();

            presenceCubit.tickFromIdleWatch();
            async.flushMicrotasks();
            expect(service.computeCalls, callsWithTeamTab);

            await chatCubit.close();
            await presenceCubit.close();
            if (tmp.existsSync()) {
              tmp.deleteSync(recursive: true);
            }
          }),
        );
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('reuses runtime roster and presence instances while idle', () {
      fakeAsync((async) {
        final service = _TrackingPresenceService();
        final cubit = MemberPresenceCubit(
          storage: fakeHomeStorage(),
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          memberPresenceService: service,
        );
        addTearDown(() async {
          await cubit.close();
        });

        const team = TeamProfile(
          id: 'team-a',
          name: 'A',
          members: [TeamMemberConfig(id: 'm-lead', name: 'team-lead')],
        );
        final shell = _FakeTerminalSession(executable: 'test');

        void pumpFrame() {
          SchedulerBinding.instance.handleBeginFrame(Duration.zero);
          SchedulerBinding.instance.handleDrawFrame();
        }

        cubit.attachPresenceUi();
        cubit.syncPresenceTeam(team);
        cubit.updateTarget(
          PresenceTarget(
            cliTeamName: 'team-a-1',
            memberToolConfigDir: '/tmp/cfg',
            shells: {'m-lead': shell},
          ),
        );

        pumpFrame();
        async.elapse(const Duration(milliseconds: 50));
        async.flushMicrotasks();
        pumpFrame();

        final firstMembers = service.lastMembers;
        final firstPresence = cubit.state.presence['m-lead'];
        expect(firstMembers, isNotNull);
        expect(firstPresence, isNotNull);

        pumpFrame();
        cubit.tickFromIdleWatch();
        async.elapse(const Duration(milliseconds: 50));
        async.flushMicrotasks();
        pumpFrame();

        expect(service.computeCalls, greaterThan(1));
        expect(identical(service.lastMembers, firstMembers), isTrue);
        expect(
          identical(cubit.state.presence['m-lead'], firstPresence),
          isTrue,
        );
      });
    });
  });
}
