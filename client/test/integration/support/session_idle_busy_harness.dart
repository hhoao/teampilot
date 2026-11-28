import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/member_presence_cubit.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot_common/agent_id.dart';

import 'connected_recording_shell.dart';
import 'integration_prerequisites.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';

/// Running + connected fake shell so idle-watch and presence treat it as live.
class RunningConnectedFakeShell extends TerminalSession {
  RunningConnectedFakeShell({required super.executable})
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isRunning => true;

  @override
  bool get isConnecting => false;

  @override
  bool get isConnected => true;

  @override
  void dispose() {}
}

const kIdleBusyMixedTeam = TeamProfile(
  id: 'it-idle-busy-mixed',
  name: 'Idle/Busy IT',
  teamMode: TeamMode.mixed,
  members: [
    TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
    TeamMemberConfig(id: 'worker-1', name: 'developer'),
  ],
);

/// Loopback `/idle` on the teammate-bus HTTP server (same port as `/mcp`).
Uri idleEndpointFromMcp(Uri mcpEndpoint) => mcpEndpoint.replace(path: '/idle');

Future<void> postMemberIdle(
  Uri idleEndpoint,
  String memberId, {
  required String sessionId,
}) async {
  IntegrationPrerequisites.resetHttpOverrides();
  final client = HttpClient();
  try {
    final req = await client.postUrl(idleEndpoint);
    req.headers.set(teammateBusMcpMemberHeader, memberId);
    req.headers.set(teammateBusMcpSessionHeader, sessionId);
    final resp = await req.close();
    await resp.drain();
  } finally {
    client.close(force: true);
  }
}

/// Opens a mixed team session tab and wires connected recording shells + running bus members.
Future<
  ({
    String sessionId,
    ConnectedRecordingShell leadShell,
    ConnectedRecordingShell workerShell,
  })
>
openMixedSessionWithShells({
  required ChatCubit cubit,
  required SessionRepository repo,
  required PostFrameTestHarness postFrame,
}) async {
  final workspace = await repo.createWorkspace([WorkspaceFolder(path: '/tmp')]);
  final session = (await repo.createSession(
    workspace.workspaceId,
    sessionTeam: kIdleBusyMixedTeam.id,
    rosterMembers: kIdleBusyMixedTeam.members,

    memberClis: {
      for (final m in kIdleBusyMixedTeam.members) m.id: const AgentId('claude'),
    },
  )).session;

  await cubit.requestOpenSession(
    SessionOpenRequest(
      session: session,
      team: kIdleBusyMixedTeam,
      member: kIdleBusyMixedTeam.members.first,
      repo: repo,
      connectImmediately: false,
    ),
  );
  await waitUntil(
    () => cubit.activeTab?.teamBus != null,
    pump: () async {
      await postFrame.flush();
      await drainPendingAsyncWork();
    },
  );

  final tab = cubit.activeTab!;
  final bus = tab.teamBus;
  expect(
    bus,
    isNotNull,
    reason:
        'deferred team opens must complete launch preparation and install TeamBus',
  );
  final installedBus = bus!;
  final leadShell = await ConnectedRecordingShell.connect();
  final workerShell = await ConnectedRecordingShell.connect();
  tab.attachShell('team-lead', leadShell.session);
  tab.attachShell('worker-1', workerShell.session);
  final bootAt = DateTime.now().subtract(const Duration(seconds: 5));
  leadShell.session.activityTracker.latchBootFrameReadyForTest(bootAt);
  workerShell.session.activityTracker.latchBootFrameReadyForTest(bootAt);
  installedBus.markMemberRunning('team-lead');
  installedBus.markMemberRunning('worker-1');
  cubit.pushPresenceTarget();
  await postFrame.flush();
  await pumpSchedulerFrames();

  return (
    sessionId: session.sessionId,
    leadShell: leadShell,
    workerShell: workerShell,
  );
}

void bindPresenceForPolling({
  required ChatCubit chatCubit,
  required MemberPresenceCubit presenceCubit,
}) {
  chatCubit.bindPresenceCubit(presenceCubit);
  presenceCubit.attachPresenceUi();
  presenceCubit.syncPresenceTeam(kIdleBusyMixedTeam);
}

Future<void> waitForPresencePoll({ChatCubit? cubit}) async {
  cubit?.debugTickIdleWatch();
  await Future<void>.delayed(const Duration(milliseconds: 150));
}

/// [MemberPresenceCubit] schedules via [SchedulerBinding], not [PostFrameTestHarness].
Future<void> pumpSchedulerFrames({int frames = 2}) async {
  for (var i = 0; i < frames; i++) {
    SchedulerBinding.instance.handleBeginFrame(Duration.zero);
    SchedulerBinding.instance.handleDrawFrame();
    await pumpEventQueue();
  }
}

/// Arms [TerminalActivityTracker] past the boot-quiet window for deterministic tests.
void armActivityTracker(TerminalSession shell) {
  shell.activityTracker.reset();
  shell.activityTracker.isWorking;
  shell.activityTracker.markActive();
  shell.activityTracker.latchBootFrameReadyForTest(
    DateTime.now().subtract(const Duration(seconds: 5)),
  );
}

/// Backdates the per-turn fingerprint baseline so [isQuietAfterTurnPtyActivity]
/// is true on the next idle-watch tick.
void simulateFingerprintQuietGap(
  TerminalSession shell, {
  Duration ago = const Duration(seconds: 5),
}) {
  shell.activityTracker.notePtyBytes(
    Uint8List.fromList('fingerprint-quiet\n'.codeUnits),
    DateTime.now().subtract(ago),
  );
}
