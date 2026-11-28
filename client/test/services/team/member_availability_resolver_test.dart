import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/member_presence.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/runtime/member_coordination.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../chat/team_bus/support/fake_member_launcher.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  group('MemberCoordination availability', () {
    test('booting until PTY frame is stable', () {
      final shell = _ConnectedShell();
      shell.activityTracker.reset();
      expect(_resolve(shell, bus: null), MemberAvailability.booting);

      shell.activityTracker.latchBootFrameReadyForTest();
      expect(_resolve(shell, bus: null), MemberAvailability.idle);
    });

    test('personal userTurnActive shows working when PTY is quiet', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(milliseconds: 3000)),
        )
        ..markUserTurnStarted();

      expect(
        MemberCoordination.resolve(
          shell: shell,
          member: const TeamMemberConfig(id: 'solo', name: 'solo'),
          team: const TeamProfile(id: '', name: ''),
          teamMode: TeamMode.native,
          globalPresets: const [],
          bus: null,
          claudeRosterWorking: false,
          usesClaudeRoster: false,
          usesShellActivity: true,
        ).availability(),
        MemberAvailability.working,
        reason: 'submit success latches turn before PTY bytes arrive',
      );
    });

    test('isReadyForAutomationInput false while booting', () {
      final shell = _ConnectedShell();
      shell.activityTracker.reset();
      expect(
        MemberCoordination.resolve(
          shell: shell,
          member: const TeamMemberConfig(id: 'worker', name: 'worker'),
          team: const TeamProfile(id: 't', name: 'T', teamMode: TeamMode.mixed),
          teamMode: TeamMode.mixed,
          globalPresets: const [],
          bus: null,
          claudeRosterWorking: false,
          usesClaudeRoster: false,
          usesShellActivity: true,
        ).isReadyForAutomationInput(),
        isFalse,
      );
      shell.activityTracker.latchBootFrameReadyForTest();
      expect(
        MemberCoordination.resolve(
          shell: shell,
          member: const TeamMemberConfig(id: 'worker', name: 'worker'),
          team: const TeamProfile(id: 't', name: 'T', teamMode: TeamMode.mixed),
          teamMode: TeamMode.mixed,
          globalPresets: const [],
          bus: null,
          claudeRosterWorking: false,
          usesClaudeRoster: false,
          usesShellActivity: true,
        ).isReadyForAutomationInput(),
        isTrue,
      );
    });

    test(
      'mixed forceWait: idle at prompt, automation waits for wait_for_message',
      () {
        final shell = _ConnectedShell()
          ..activityTracker.latchBootFrameReadyForTest();
        final bus = TeamBus(launcher: FakeMemberLauncher());
        bus.declareMember(
          AgentNode.test(
            memberId: 'worker',
            lifecycle: MemberLifecycle.running,
            activity: MemberActivity.turnDoneReady,
          ),
        );

        expect(
          _resolve(shell, bus: bus),
          MemberAvailability.idle,
          reason: 'turnDoneReady at prompt is idle once TUI is stable',
        );
        expect(
          MemberCoordination.resolve(
            shell: shell,
            member: const TeamMemberConfig(id: 'worker', name: 'worker'),
            team: const TeamProfile(
              id: 't',
              name: 'T',
              teamMode: TeamMode.mixed,
              forceWaitBeforeStop: true,
              members: [TeamMemberConfig(id: 'worker', name: 'worker')],
            ),
            teamMode: TeamMode.mixed,
            globalPresets: const [],
            bus: bus,
            claudeRosterWorking: false,
            usesClaudeRoster: false,
            usesShellActivity: false,
          ).isReadyForAutomationInput(),
          isFalse,
          reason: 'scheduled inject still waits for wait_for_message',
        );

        bus.declareMember(
          AgentNode.test(
            memberId: 'worker',
            lifecycle: MemberLifecycle.running,
            activity: MemberActivity.turnDoneBusWait,
          ),
        );
        expect(_resolve(shell, bus: bus), MemberAvailability.idle);
        expect(
          MemberCoordination.resolve(
            shell: shell,
            member: const TeamMemberConfig(id: 'worker', name: 'worker'),
            team: const TeamProfile(
              id: 't',
              name: 'T',
              teamMode: TeamMode.mixed,
              forceWaitBeforeStop: true,
              members: [TeamMemberConfig(id: 'worker', name: 'worker')],
            ),
            teamMode: TeamMode.mixed,
            globalPresets: const [],
            bus: bus,
            claudeRosterWorking: false,
            usesClaudeRoster: false,
            usesShellActivity: false,
          ).isReadyForAutomationInput(),
          isTrue,
        );
      },
    );

    test('mixed pre-submit doorbell is idle when PTY is quiet (crStuck)', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(milliseconds: 3000)),
        );
      final bus = TeamBus(launcher: FakeMemberLauncher());
      final node = AgentNode.test(
        memberId: 'worker',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
      )..doorbelled = true;
      bus.declareMember(node);

      expect(
        _resolve(shell, bus: bus),
        MemberAvailability.idle,
        reason: 'doorbell not yet submitted — no bus in-turn',
      );
    });

    test(
      'mixed shows working after mail doorbell submitted with quiet PTY',
      () {
        final shell = _ConnectedShell()
          ..activityTracker.latchBootFrameReadyForTest(
            DateTime.now().subtract(const Duration(milliseconds: 3000)),
          );
        final bus = TeamBus(launcher: FakeMemberLauncher());
        final node = AgentNode.test(
          memberId: 'worker',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.turnDoneReady,
        )..doorbelled = true;
        bus.declareMember(node);

        bus.noteMailDeliverySubmitted('worker');

        expect(
          _resolve(shell, bus: bus),
          MemberAvailability.working,
          reason: 'submitted doorbell starts agent turn even when PTY is quiet',
        );
      },
    );

    test('mixed operator turn shows working when PTY quiet after submit', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(milliseconds: 3000)),
        );
      final bus = TeamBus(launcher: FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'worker',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
        ),
      );

      expect(
        _resolve(shell, bus: bus),
        MemberAvailability.working,
        reason: 'bus in-turn after successful submit — no PTY bytes needed',
      );
    });

    test('mixed parked wait_for_message stays idle', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest();
      final bus = TeamBus(launcher: FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'worker',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.turnDoneBusWait,
        ),
      );

      expect(_resolve(shell, bus: bus), MemberAvailability.idle);
    });

    test('mixed in-turn is working when PTY has recent activity', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest();
      shell.activityTracker.markActive();

      final bus = TeamBus(launcher: FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'worker',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.active,
        ),
      );

      expect(_resolve(shell, bus: bus), MemberAvailability.working);
    });

    test('push-CLI PTY churn without turn signal stays idle', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest();
      shell.activityTracker.markActive();
      expect(shell.activityTracker.isWorking, isTrue);

      final bus = TeamBus(launcher: FakeMemberLauncher());
      bus.declareMember(
        AgentNode.test(
          memberId: 'worker',
          cli: 'cursor',
          lifecycle: MemberLifecycle.running,
          activity: MemberActivity.turnDoneReady,
        ),
      );

      expect(
        _resolvePushCli(shell, bus: bus),
        MemberAvailability.idle,
        reason:
            'startup PTY activity must not flip working before a turn signal',
      );
    });

    test('push-CLI doorbell allows PTY working when terminal is active', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest();
      shell.activityTracker.markActive();

      final bus = TeamBus(launcher: FakeMemberLauncher());
      final node = AgentNode.test(
        memberId: 'worker',
        cli: 'cursor',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
      )..doorbelled = true;
      bus.declareMember(node);

      expect(_resolvePushCli(shell, bus: bus), MemberAvailability.working);
    });

    test('push-CLI agent in-turn with PTY activity shows working', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest();
      shell.activityTracker.markActive();

      final bus = TeamBus(launcher: FakeMemberLauncher());
      final node = AgentNode.test(
        memberId: 'worker',
        cli: 'cursor',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.active,
      );
      bus.declareMember(node);

      expect(_resolvePushCli(shell, bus: bus), MemberAvailability.working);
    });

    test('push-CLI doorbell not yet submitted is idle when PTY is quiet', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(milliseconds: 3000)),
        );

      final bus = TeamBus(launcher: FakeMemberLauncher());
      final node = AgentNode.test(
        memberId: 'worker',
        cli: 'cursor',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
      )..doorbelled = true;
      bus.declareMember(node);

      expect(
        _resolvePushCli(shell, bus: bus),
        MemberAvailability.idle,
        reason:
            'unconsumed doorbell must not pin working when terminal is still',
      );
    });

    test('push-CLI doorbell submitted shows working when PTY is quiet', () {
      final shell = _ConnectedShell()
        ..activityTracker.latchBootFrameReadyForTest(
          DateTime.now().subtract(const Duration(milliseconds: 3000)),
        );

      final bus = TeamBus(launcher: FakeMemberLauncher());
      final node = AgentNode.test(
        memberId: 'worker',
        cli: 'cursor',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneReady,
      )..doorbelled = true;
      bus.declareMember(node);
      bus.noteMailDeliverySubmitted('worker');

      expect(_resolvePushCli(shell, bus: bus), MemberAvailability.working);
    });
  });
}

MemberAvailability _resolve(TerminalSession shell, {required TeamBus? bus}) {
  return MemberCoordination.resolve(
    shell: shell,
    member: const TeamMemberConfig(id: 'worker', name: 'worker'),
    team: const TeamProfile(
      id: 't',
      name: 'T',
      teamMode: TeamMode.mixed,
      members: [TeamMemberConfig(id: 'worker', name: 'worker')],
    ),
    teamMode: TeamMode.mixed,
    globalPresets: const [],
    bus: bus,
    claudeRosterWorking: false,
    usesClaudeRoster: false,
    usesShellActivity: false,
  ).availability();
}

MemberAvailability _resolvePushCli(
  TerminalSession shell, {
  required TeamBus bus,
}) {
  return MemberCoordination.resolve(
    shell: shell,
    member: const TeamMemberConfig(
      id: 'worker',
      name: 'worker',
      cli: AgentId('cursor'),
    ),
    team: const TeamProfile(
      id: 't',
      name: 'T',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      members: [
        TeamMemberConfig(id: 'worker', name: 'worker', cli: AgentId('cursor')),
      ],
    ),
    teamMode: TeamMode.mixed,
    globalPresets: const [],
    bus: bus,
    claudeRosterWorking: false,
    usesClaudeRoster: false,
    usesShellActivity: false,
  ).availability();
}

class _ConnectedShell extends TerminalSession {
  _ConnectedShell()
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executable: 'claude',
        validateLaunch: false,
        fs: InMemoryFilesystem(),
      );

  @override
  bool get isConnecting => false;

  @override
  bool get isConnected => true;

  @override
  bool get isRunning => true;
}
