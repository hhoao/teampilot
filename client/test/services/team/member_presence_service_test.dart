import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/member_presence.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/runtime/member_presence_service.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';

import '../chat/team_bus/support/fake_member_launcher.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart' as kernel;

import '../../support/in_memory_filesystem.dart';

void main() {
  test('acpCubitMemberPresence maps launching/ready/working/ended', () {
    expect(
      acpCubitMemberPresence(
        launching: true,
        ended: false,
        inTurn: false,
      ).connection,
      MemberConnection.connecting,
    );
    expect(
      acpCubitMemberPresence(launching: false, ended: false, inTurn: false),
      const MemberPresence(
        connection: MemberConnection.connected,
        availability: MemberAvailability.idle,
      ),
    );
    expect(
      acpCubitMemberPresence(
        launching: false,
        ended: false,
        inTurn: true,
      ).isWorking,
      isTrue,
    );
    expect(
      acpCubitMemberPresence(
        launching: false,
        ended: true,
        inTurn: false,
      ).isOffline,
      isTrue,
    );
  });

  test(
    'native roster activity is read through the registered capability',
    () async {
      const cli = AgentId('claude');
      final roster = _FakeRosterActivity();
      final capabilities = _RosterExecutionCapabilities(roster);
      final service = MemberPresenceService(
        executionCapabilities: capabilities,
      );
      final shell = _ConnectedShell(capabilities: capabilities)
        ..activityTracker.latchBootFrameReadyForTest();

      final presence = await service.compute(
        teamCli: cli,
        members: const [TeamMemberConfig(id: 'dev', name: 'Developer')],
        cliTeamName: 'team-a',
        memberToolConfigDir: '/cfg',
        shells: {'dev': shell},
        session: _session(cli: cli),
      );

      expect(roster.configDir, '/cfg');
      expect(roster.teamName, 'team-a');
      expect(presence['dev']!.availability, MemberAvailability.working);
    },
  );

  test('compute maps connection and flashskyai availability', () async {
    final service = MemberPresenceService(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
    );
    final shell = TerminalSession(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executable: 'flashskyai',
      validateLaunch: false,
      fs: InMemoryFilesystem(),
    );
    shell.activityTracker.markActive();

    final presence = await service.compute(
      teamCli: const AgentId('flashskyai'),
      members: const [TeamMemberConfig(id: 'team-lead', name: 'team-lead')],
      cliTeamName: 't-1',
      memberToolConfigDir: null,
      shells: {'team-lead': shell},
    );

    expect(presence['team-lead']!.connection, MemberConnection.offline);
    expect(presence['team-lead']!.availability, isNull);
  });

  test(
    'connected flashskyai shell uses activity tracker after boot frame',
    () async {
      final service = MemberPresenceService(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
      );
      final shell = _ConnectedShell();
      shell.activityTracker.reset();
      expect(
        shell.activityTracker.isBootFrameReady,
        isFalse,
        reason: 'no PTY bytes yet',
      );

      final booting = await service.compute(
        teamCli: const AgentId('flashskyai'),
        members: const [TeamMemberConfig(id: 'dev', name: 'developer')],
        cliTeamName: 't-1',
        memberToolConfigDir: null,
        shells: {'dev': shell},
        session: _session(cli: AgentId('flashskyai')),
      );
      expect(booting['dev']!.availability, MemberAvailability.booting);

      shell.activityTracker.latchBootFrameReadyForTest();
      shell.activityTracker.markActive();
      expect(shell.activityTracker.isWorking, isTrue);

      final working = await service.compute(
        teamCli: const AgentId('flashskyai'),
        members: const [TeamMemberConfig(id: 'dev', name: 'developer')],
        cliTeamName: 't-1',
        memberToolConfigDir: null,
        shells: {'dev': shell},
        session: _session(cli: AgentId('flashskyai')),
      );
      expect(working['dev']!.availability, MemberAvailability.working);
    },
  );

  test('mixed session: booting only until PTY frame is stable', () async {
    final service = MemberPresenceService(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
    );
    final shell = _ConnectedShell()
      ..activityTracker.latchBootFrameReadyForTest();
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(AgentNode.test(memberId: 'waiter'));
    bus.markMemberRunning('waiter');

    final atPrompt = await service.compute(
      teamCli: const AgentId('claude'),
      members: const [TeamMemberConfig(id: 'waiter', name: 'waiter')],
      cliTeamName: 't-1',
      memberToolConfigDir: '/tmp/cfg',
      shells: {'waiter': shell},
      session: PresenceSessionContext(
        team: const TeamProfile(
          id: 't',
          name: 'T',
          teamMode: TeamMode.mixed,
          members: [TeamMemberConfig(id: 'waiter', name: 'waiter')],
        ),
        teamBus: bus,
      ),
    );
    expect(atPrompt['waiter']!.availability, MemberAvailability.idle);

    shell.activityTracker.reset();
    final booting = await service.compute(
      teamCli: const AgentId('claude'),
      members: const [TeamMemberConfig(id: 'waiter', name: 'waiter')],
      cliTeamName: 't-1',
      memberToolConfigDir: '/tmp/cfg',
      shells: {'waiter': shell},
      session: PresenceSessionContext(
        team: const TeamProfile(
          id: 't',
          name: 'T',
          teamMode: TeamMode.mixed,
          members: [TeamMemberConfig(id: 'waiter', name: 'waiter')],
        ),
        teamBus: bus,
      ),
    );
    expect(booting['waiter']!.availability, MemberAvailability.booting);

    shell.activityTracker.latchBootFrameReadyForTest();
    bus.declareMember(
      AgentNode.test(
        memberId: 'waiter',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneBusWait,
      ),
    );
    final idle = await service.compute(
      teamCli: const AgentId('claude'),
      members: const [TeamMemberConfig(id: 'waiter', name: 'waiter')],
      cliTeamName: 't-1',
      memberToolConfigDir: '/tmp/cfg',
      shells: {'waiter': shell},
      session: PresenceSessionContext(
        team: const TeamProfile(
          id: 't',
          name: 'T',
          teamMode: TeamMode.mixed,
          members: [TeamMemberConfig(id: 'waiter', name: 'waiter')],
        ),
        teamBus: bus,
      ),
    );
    expect(idle['waiter']!.availability, MemberAvailability.idle);
  });

  test('session context only consulted for connected members', () async {
    final service = MemberPresenceService(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
    );
    final bus = TeamBus(launcher: FakeMemberLauncher());

    final presence = await service.compute(
      teamCli: const AgentId('codex'),
      members: const [TeamMemberConfig(id: 'offline', name: 'offline')],
      cliTeamName: 't-1',
      memberToolConfigDir: null,
      shells: const {},
      session: PresenceSessionContext(
        team: const TeamProfile(id: 't', name: 'T', teamMode: TeamMode.mixed),
        teamBus: bus,
      ),
    );

    expect(presence['offline']!.connection, MemberConnection.offline);
    expect(presence['offline']!.availability, isNull);
  });

  test(
    'mixed ACP seat without a PTY is connected from the ACP lookup',
    () async {
      final service = MemberPresenceService(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
      );
      final presence = await service.compute(
        teamCli: const AgentId('cursor'),
        members: const [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
        cliTeamName: 't-1',
        memberToolConfigDir: '/tmp/cfg',
        shells: const {},
        session: PresenceSessionContext(
          team: const TeamProfile(
            id: 't',
            name: 'T',
            teamMode: TeamMode.mixed,
            members: [TeamMemberConfig(id: 'team-lead', name: 'Lead')],
          ),
          acpSeatPresence: (id) => id == 'team-lead'
              ? const MemberPresence(
                  connection: MemberConnection.connected,
                  availability: MemberAvailability.idle,
                )
              : null,
        ),
      );

      expect(presence['team-lead']!.connection, MemberConnection.connected);
      expect(presence['team-lead']!.availability, MemberAvailability.idle);
    },
  );

  test('mixed ACP launching seat is connecting, not offline', () async {
    final service = MemberPresenceService(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
    );
    final presence = await service.compute(
      teamCli: const AgentId('cursor'),
      members: const [TeamMemberConfig(id: 'architect', name: 'Architect')],
      cliTeamName: 't-1',
      memberToolConfigDir: null,
      shells: const {},
      session: PresenceSessionContext(
        team: const TeamProfile(id: 't', name: 'T', teamMode: TeamMode.mixed),
        acpSeatPresence: (_) =>
            const MemberPresence(connection: MemberConnection.connecting),
      ),
    );

    expect(presence['architect']!.connection, MemberConnection.connecting);
    expect(presence['architect']!.availability, isNull);
  });

  test('materializing bus member without a shell is connecting', () async {
    final service = MemberPresenceService(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
    );
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(
        memberId: 'builder-0',
        lifecycle: MemberLifecycle.materializing,
      ),
    );

    final presence = await service.compute(
      teamCli: const AgentId('cursor'),
      members: const [TeamMemberConfig(id: 'builder-0', name: 'Builder')],
      cliTeamName: 't-1',
      memberToolConfigDir: '/tmp/cfg',
      shells: const {},
      session: PresenceSessionContext(
        team: const TeamProfile(id: 't', name: 'T', teamMode: TeamMode.mixed),
        teamBus: bus,
      ),
    );

    expect(presence['builder-0']!.connection, MemberConnection.connecting);
  });
}

PresenceSessionContext _session({AgentId cli = const AgentId('claude')}) =>
    PresenceSessionContext(
      team: TeamProfile(id: 't', name: 'T', cli: cli),
    );

class _ConnectedShell extends TerminalSession {
  _ConnectedShell({AgentExecutionCapabilities? capabilities})
    : super(
        executionCapabilities:
            capabilities ?? AgentCatalog.instance.executionCapabilities,
        executable: 'flashskyai',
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

class _FakeRosterActivity implements RosterActivityCapability {
  String? configDir;
  String? teamName;

  @override
  String rosterConfigPath({
    required String configDir,
    required String teamName,
  }) => '$configDir/teams/$teamName/config.json';

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String configDir,
    required String teamName,
  }) async {
    this.configDir = configDir;
    this.teamName = teamName;
    return const {'dev': true};
  }

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) => workingByName[memberId] ?? false;
}

class _RosterExecutionCapabilities implements AgentExecutionCapabilities {
  _RosterExecutionCapabilities(this.roster);

  final RosterActivityCapability roster;
  final AgentExecutionCapabilities _delegate =
      AgentCatalog.instance.executionCapabilities;

  @override
  T? capability<T extends AgentCapability>(AgentId id) {
    if (T == RosterActivityCapability) return roster as T;
    return _delegate.capability<T>(id);
  }

  @override
  Iterable<T> capabilitiesOf<T extends AgentCapability>(AgentId id) =>
      _delegate.capabilitiesOf<T>(id);

  @override
  kernel.AgentDefinition? definition(AgentId id) => _delegate.definition(id);

  @override
  kernel.AgentManifest? manifest(AgentId id) => _delegate.manifest(id);

  @override
  Iterable<kernel.AgentDefinition> get all => _delegate.all;
}
