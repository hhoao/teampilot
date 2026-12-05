import 'dart:async';

import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/services/chat/launch/session_launch_host.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_executor.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/launch/connect/session_shell_connect_port.dart';
import 'package:teampilot/services/chat/launch/connect/connect_shell_result.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../../../support/fake_terminal_session.dart';
import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

void main() {
  late List<String> events;
  late _FakeHost host;
  late _FakePreparation preparation;
  late _RecordingConnector shellConnector;
  late SessionConnectExecutor executor;
  late SessionConnectJob job;

  setUp(() {
    events = <String>[];
    host = _FakeHost();
    preparation = _FakePreparation(events, host);
    shellConnector = _RecordingConnector(host, events);
    executor = SessionConnectExecutor(
      preparation: preparation,
      shellConnector: shellConnector,
    );
    job = _job();
  });

  test(
    'executor persists, readies, resolves, installs, then attaches',
    () async {
      await executor.execute(job);

      expect(events, <String>[
        'persist',
        'ensure-ready',
        'resolve-member',
        'install-team-runtime',
        'attach-member-acp',
        'acquire-shell',
        'connect-shell',
      ]);
    },
  );

  test(
    'simple claude acp session attaches ACP and skips shell stages',
    () async {
      job = _job(cli: const AgentId('claude'), acp: true, simple: true);

      await executor.execute(job);

      expect(events, <String>['persist', 'ensure-ready', 'attach-acp']);
      expect(events, isNot(contains('resolve-member')));
      expect(shellConnector.connectCalls, 0);
    },
  );

  test('simple claude PTY session falls through to the shell', () async {
    job = _job(cli: const AgentId('claude'), acp: false, simple: true);

    await executor.execute(job);

    expect(events, contains('resolve-member'));
    expect(events, contains('connect-shell'));
  });

  test(
    'simple codex acp session attaches ACP and skips shell stages',
    () async {
      job = _job(cli: const AgentId('codex'), acp: true, simple: true);

      await executor.execute(job);

      expect(events, <String>['persist', 'ensure-ready', 'attach-acp']);
      expect(events, isNot(contains('resolve-member')));
      expect(shellConnector.connectCalls, 0);
    },
  );

  test('simple codex PTY session falls through to the shell', () async {
    job = _job(cli: const AgentId('codex'), acp: false, simple: true);

    await executor.execute(job);

    expect(events, contains('resolve-member'));
    expect(events, contains('connect-shell'));
  });

  test('mixed ACP seat attaches after TeamBus and skips PTY', () async {
    job = _mixedAcpJob();
    preparation.memberAcpHandled = true;

    await executor.execute(job);

    expect(events, <String>[
      'persist',
      'ensure-ready',
      'resolve-member',
      'install-team-runtime',
      'attach-member-acp',
    ]);
    expect(shellConnector.connectCalls, 0);
  });

  test('mixed ACP success reports attached for fan-out', () async {
    job = _mixedAcpJob();
    preparation.memberAcpHandled = true;
    final results = <ConnectShellResult>[];
    executor = SessionConnectExecutor(
      preparation: preparation,
      shellConnector: shellConnector,
      onResult: (job, session, resolved, result) => results.add(result),
    );
    await executor.execute(job);
    expect(results, [ConnectShellResult.attached]);
  });

  test('mixed ACP attach false falls through to PTY', () async {
    job = _mixedAcpJob();
    preparation.memberAcpHandled = false;
    await executor.execute(job);
    expect(events, contains('connect-shell'));
  });

  test(
    'ACP-only CLI does not open a PTY when member attach declines',
    () async {
      job = _mixedAcpJob();
      preparation
        ..memberAcpHandled = false
        ..ptySupported = false;

      await executor.execute(job);

      expect(events, isNot(contains('acquire-shell')));
      expect(events, isNot(contains('connect-shell')));
      expect(shellConnector.connectCalls, 0);
      expect(preparation.failedMemberIds, <String>['member-1']);
      expect(preparation.failureReports, 0);
    },
  );

  test('mixed ACP attach throw does not open PTY', () async {
    job = _mixedAcpJob();
    preparation.memberAcpError = StateError('adapter missing');
    final results = <ConnectShellResult>[];
    executor = SessionConnectExecutor(
      preparation: preparation,
      shellConnector: shellConnector,
      onResult: (job, session, resolved, result) => results.add(result),
    );

    await executor.execute(job);

    expect(shellConnector.connectCalls, 0);
    expect(events, isNot(contains('connect-shell')));
    expect(results, isEmpty);
    expect(preparation.failedMemberIds, <String>['member-1']);
    expect(preparation.failureReports, 0);
  });

  test('executor reports the attachment result after connect', () async {
    final results = <ConnectShellResult>[];
    executor = SessionConnectExecutor(
      preparation: preparation,
      shellConnector: shellConnector,
      onResult: (job, session, resolved, result) {
        results.add(result);
      },
    );

    await executor.execute(job);

    expect(results, [ConnectShellResult.attached]);
  });

  test(
    'executor propagates a failed result for waiting reconnect jobs',
    () async {
      job = _job(propagateErrors: true);
      shellConnector.result = ConnectShellResult.failed;

      await expectLater(
        executor.execute(job),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'session reconnect failed',
          ),
        ),
      );
    },
  );

  test(
    'executor prepares deferred team tabs without attaching a shell',
    () async {
      job = _job(connectShell: false);

      await executor.execute(job);

      expect(events, <String>[
        'persist',
        'ensure-ready',
        'resolve-member',
        'install-team-runtime',
        'mark-deferred-ready',
      ]);
      expect(shellConnector.connectCalls, 0);
    },
  );

  test('deferred simple ACP job never attaches the adapter', () async {
    // Opening an ACP session with "start terminal on open" off must not spawn
    // the agent: staging is enough, the runtime attaches on the first send.
    job = _job(
      cli: const AgentId('claude'),
      acp: true,
      simple: true,
      connectShell: false,
    );

    await executor.execute(job);

    expect(events, <String>['persist', 'ensure-ready']);
    expect(events, isNot(contains('attach-acp')));
    expect(events, isNot(contains('acquire-shell')));
    expect(shellConnector.connectCalls, 0);
  });

  test(
    'executor stops without attachment when the job becomes stale',
    () async {
      preparation.valid = false;

      await executor.execute(job);

      expect(events, isEmpty);
      expect(shellConnector.connectCalls, 0);
    },
  );

  test(
    'executor stops after an awaited preparation stage becomes stale',
    () async {
      final ensureReadyEntered = Completer<void>();
      final releaseEnsureReady = Completer<void>();
      preparation
        ..ensureReadyEntered = ensureReadyEntered
        ..releaseEnsureReady = releaseEnsureReady;

      final execution = executor.execute(job);
      await ensureReadyEntered.future;
      preparation.valid = false;
      releaseEnsureReady.complete();
      await execution;

      expect(events, <String>['persist', 'ensure-ready']);
      expect(shellConnector.connectCalls, 0);
    },
  );

  test('a pre-attach failure keeps the tab and reports the error', () async {
    preparation.persistError = StateError('persist failed');

    await executor.execute(job);

    expect(preparation.failureReports, 1);
    expect(host.launchErrors, contains(job.sessionId));
  });

  test(
    'executor clears temporary remote resources after connector failure',
    () async {
      shellConnector.connectorError = StateError('attach failed');

      await executor.execute(job);

      expect(shellConnector.cleanedMemberIds, <String>['member-1']);
      expect(host.finishedSessionIds, contains(job.sessionId));
    },
  );

  test('connector failure settles the member materialization waiter', () async {
    shellConnector.result = ConnectShellResult.failed;
    final settled = preparation.materializationSettled;

    await executor.execute(job);
    await settled.future.timeout(const Duration(milliseconds: 200));

    expect(preparation.failedMemberIds, <String>['member-1']);
  });

  test(
    'thrown connector failure settles the member materialization waiter',
    () async {
      shellConnector.connectorError = StateError('attach failed');
      final settled = preparation.materializationSettled;

      await executor.execute(job);
      await settled.future.timeout(const Duration(milliseconds: 200));

      expect(preparation.failedMemberIds, <String>['member-1']);
    },
  );

  test(
    'executor cleans the resolved member when connect fails after staleness',
    () async {
      const resolvedMember = TeamMemberConfig(
        id: 'resolved-member',
        name: 'Resolved Member',
      );
      final connectEntered = Completer<void>();
      final releaseConnect = Completer<void>();
      preparation.resolvedMember = resolvedMember;
      shellConnector
        ..connectorError = StateError('attach failed')
        ..connectEntered = connectEntered
        ..releaseConnect = releaseConnect;

      final execution = executor.execute(job);
      await connectEntered.future;
      preparation.valid = false;
      releaseConnect.complete();
      await execution;

      expect(shellConnector.cleanedMemberIds, <String>[resolvedMember.id]);
      expect(host.launchErrors, isEmpty);
    },
  );

  test(
    'cleanup failure preserves the connector error and stack trace',
    () async {
      final connectorError = StateError('attach failed');
      final connectorStackTrace = StackTrace.fromString('connector stack');
      shellConnector
        ..connectorError = connectorError
        ..connectorStackTrace = connectorStackTrace
        ..cleanupError = StateError('cleanup failed');

      await executor.execute(job);

      expect(host.launchErrors, <String>[job.sessionId]);
      expect(host.errors.single, same(connectorError));
      expect(host.stackTraces.single, same(connectorStackTrace));
    },
  );
}

SessionConnectJob _job({
  bool connectShell = true,
  bool propagateErrors = false,
  AgentId? cli,
  bool acp = false,
  bool simple = false,
  List<TeamMemberConfig>? members,
  String? sessionTeam,
  bool bindingAcp = false,
}) {
  final workspace = Workspace(workspaceId: 'workspace-1', createdAt: 1);
  final roster =
      members ??
      const <TeamMemberConfig>[
        TeamMemberConfig(id: 'member-1', name: 'Member'),
      ];
  final member = roster.first;
  final team = TeamProfile(
    id: 'team-1',
    name: 'Team',
    members: roster,
    teamMode: bindingAcp ? TeamMode.mixed : TeamMode.native,
  );
  final session = AppSession(
    sessionId: 'session-1',
    workspaceId: workspace.workspaceId,
    sessionTeam: sessionTeam ?? (simple ? '' : team.id),
    cli: cli,
    protocol: acp ? AgentProtocol.acp : AgentProtocol.tui,
    members: bindingAcp
        ? <SessionMemberBinding>[
            SessionMemberBinding(
              rosterMemberId: member.id,
              taskId: 'task-1',
              protocol: AgentProtocol.acp,
            ),
          ]
        : const <SessionMemberBinding>[],
    createdAt: 1,
  );
  final request = SessionOpenRequest(
    session: session,
    workspace: workspace,
    team: team,
    member: member,
  );
  return SessionConnectJob(
    session: session,
    request: request,
    generation: 1,
    workspace: workspace,
    team: team,
    member: member,
    reason: LaunchReason.create,
    connectShell: connectShell,
    propagateErrors: propagateErrors,
  );
}

SessionConnectJob _mixedAcpJob() => _job(
  members: const <TeamMemberConfig>[
    TeamMemberConfig(id: 'member-1', name: 'Member'),
  ],
  sessionTeam: 'team-1',
  bindingAcp: true,
);

class _FakePreparation implements SessionConnectPreparationPort {
  _FakePreparation(this.events, this.host);

  final List<String> events;
  final _FakeHost host;
  final TerminalSession shell = FakeTerminalSession(fs: InMemoryFilesystem());
  bool valid = true;
  Object? persistError;
  bool memberAcpHandled = false;
  Object? memberAcpError;
  bool ptySupported = true;
  int failureReports = 0;
  final failedMemberIds = <String>[];
  final materializationSettled = Completer<void>();
  Completer<void>? ensureReadyEntered;
  Completer<void>? releaseEnsureReady;
  TeamMemberConfig? resolvedMember;

  @override
  Future<bool> attachAcpRuntime(
    SessionConnectJob job,
    AppSession session,
  ) async {
    // Only reached for ACP chat sessions; PTY fixtures return false so the
    // executor falls through to the shell stages.
    events.add('attach-acp');
    return isAcpChatSession(session);
  }

  @override
  Future<bool> attachMemberAcpRuntime(
    SessionConnectJob job,
    AppSession session,
    ResolvedLaunchMembers resolved,
  ) async {
    events.add('attach-member-acp');
    final error = memberAcpError;
    if (error != null) throw error;
    return memberAcpHandled;
  }

  @override
  Future<AppSession> persist(SessionConnectJob job) async {
    events.add('persist');
    final error = persistError;
    if (error != null) throw error;
    return job.session;
  }

  @override
  Future<AppSession?> ensureReady(
    SessionConnectJob job,
    AppSession session,
  ) async {
    events.add('ensure-ready');
    ensureReadyEntered?.complete();
    await releaseEnsureReady?.future;
    return session;
  }

  @override
  Future<ResolvedLaunchMembers> resolveMember(
    SessionConnectJob job,
    AppSession session,
  ) async {
    events.add('resolve-member');
    return (
      team: job.team,
      member: resolvedMember ?? job.member!,
      cli: const AgentId('claude'),
    );
  }

  @override
  Future<void> installTeamRuntime(
    SessionConnectJob job,
    AppSession session,
    TeamProfile? team,
  ) async {
    events.add('install-team-runtime');
  }

  @override
  Future<void> markDeferredReady(
    SessionConnectJob job,
    AppSession session,
    ResolvedLaunchMembers resolved,
  ) async {
    events.add('mark-deferred-ready');
  }

  @override
  void markConnectFailed(SessionConnectJob job, String memberId) {
    failedMemberIds.add(memberId);
    if (!materializationSettled.isCompleted) materializationSettled.complete();
  }

  @override
  TerminalSession shellForLaunch(
    SessionConnectJob job,
    AppSession session,
    ResolvedLaunchMembers resolved,
  ) {
    events.add('acquire-shell');
    return shell;
  }

  @override
  bool isValid(SessionConnectJob job) => valid;

  @override
  bool supportsPtyTransport(AgentId cli) => ptySupported;

  @override
  void reportConnectFailure(
    SessionConnectJob job,
    AppSession session,
    Object error,
    StackTrace stackTrace,
  ) {
    failureReports++;
    host.failSessionConnect(job.sessionId, 'Failed to connect session');
  }
}

class _RecordingConnector implements SessionShellConnectPort {
  _RecordingConnector(this.host, this.events);

  final _FakeHost host;
  final List<String> events;
  int connectCalls = 0;
  ConnectShellResult result = ConnectShellResult.attached;
  Object? connectorError;
  StackTrace? connectorStackTrace;
  Object? cleanupError;
  final cleanedMemberIds = <String>[];
  Completer<void>? connectEntered;
  Completer<void>? releaseConnect;

  @override
  Future<ConnectShellResult> connect({
    required String sessionId,
    required AppSession session,
    required TerminalSession shell,
    SessionRepository? repo,
    required bool launched,
    TeamProfile? team,
    TeamMemberConfig? member,
    Workspace? workspace,
  }) async {
    connectCalls++;
    events.add('connect-shell');
    connectEntered?.complete();
    await releaseConnect?.future;
    final error = connectorError;
    if (error != null) {
      final stackTrace = connectorStackTrace;
      if (stackTrace != null) Error.throwWithStackTrace(error, stackTrace);
      throw error;
    }
    return result;
  }

  @override
  Future<void> cleanupAfterFailure({
    required String sessionId,
    required String memberId,
    required Object error,
    required StackTrace stackTrace,
    required bool reportFailure,
  }) async {
    cleanedMemberIds.add(memberId);
    if (cleanupError != null) {
      // Production swallows remote-plane cleanup errors.
    }
    if (!reportFailure) return;
    host.failSessionConnect(
      sessionId,
      'Failed to connect session: $error',
      error: error,
      stackTrace: stackTrace,
    );
  }
}

class _FakeHost implements SessionLaunchHost {
  final List<String> launchErrors = <String>[];
  final List<String> finishedSessionIds = <String>[];
  final List<Object?> errors = <Object?>[];
  final List<StackTrace?> stackTraces = <StackTrace?>[];

  @override
  void failSessionConnect(
    String sessionId,
    String rawMessage, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    launchErrors.add(sessionId);
    finishedSessionIds.add(sessionId);
    errors.add(error);
    stackTraces.add(stackTrace);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  AgentExecutionCapabilities get executionCapabilities =>
      AgentCatalog.instance.executionCapabilities;
}
