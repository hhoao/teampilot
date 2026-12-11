import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/acp/acp_transport_wiring.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_launch_context.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_files.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/app/bootstrap/agent_runtime_composition.dart';
import 'package:teampilot/services/agent_runtime/production_seat_connector.dart';
import 'package:teampilot/services/agent_status/agent_status_seat_lookup_port.dart';
import 'package:teampilot/services/catalog/chat_data_snapshot.dart';
import 'package:teampilot/services/chat/launch/connect/acp_launch_environment.dart';
import 'package:teampilot/services/chat/launch/connect/acp_runtime_attach.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/launch/connect/connect_shell_result.dart';
import 'package:teampilot/services/chat/launch/connect/member_connector.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';
import 'package:teampilot/services/chat/launch/session/seat_launch_config.dart';
import '../../../support/seat_launch_fixture.dart';
import 'package:teampilot/services/chat/launch/session/tab_member_materializer.dart';
import 'package:teampilot/services/chat/launch/session_launch_service.dart';
import 'package:teampilot/services/chat/runtime/tab_session_runtime_coordinator.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart'
    show SessionLifecycleService;
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/remote/remote_member_bus_setup.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/ssh/ssh_client_factory.dart';
import '../../../support/direct_ssh_client_factory.dart';
import 'package:teampilot/services/ssh/ssh_member_session.dart';
import 'package:teampilot/services/storage/app_paths.dart';
import 'package:teampilot/services/storage/home_storage.dart';
import 'package:teampilot/services/storage/runtime_context.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart'
    show opencodeEnableQuestionToolEnvKey;

import '../../chat/team_bus/support/fake_member_launcher.dart';

import '../../../support/in_memory_filesystem.dart';

void main() {
  test('mixed transcript is per member', () {
    expect(
      acpTranscriptFileName(memberId: 'lead', personal: false),
      'acp-transcript-lead.jsonl',
    );
    expect(
      acpTranscriptFileName(memberId: null, personal: true),
      'acp-transcript.jsonl',
    );
  });

  test(
    'attachMemberAcpRuntime returns false when the seat is not ACP',
    () async {
      final harness = _Harness();
      final session = _mixedSession(protocol: AgentProtocol.tui);
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _job(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      expect(handled, isFalse);
      expect(harness.tab.acpRuntimes, isEmpty);
      expect(harness.runtime.started, isFalse);
    },
  );

  test(
    'attachMemberAcpRuntime throws when teammate-bus does not map',
    () async {
      final harness = _Harness(
        extra: const {
          'teammate-bus': {'type': 'http'},
        },
      );
      final session = _mixedSession(protocol: AgentProtocol.acp);
      final team = _mixedTeam();
      final member = _lead();

      await expectLater(
        harness.service.attachMemberAcpRuntime(
          _job(session, team, member),
          session,
          (team: team, member: member, cli: const AgentId('claude')),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'ACP teammate-bus MCP did not map to a session server',
          ),
        ),
      );
      expect(harness.tab.acpRuntimes, isEmpty);
      expect(harness.runtime.started, isFalse);
    },
  );

  test(
    'attachMemberAcpRuntime runs lifecycle gate before cubit.start',
    () async {
      final events = <String>[];
      final harness = _Harness(
        gate:
            ({
              required team,
              required member,
              required session,
              required sessionId,
              required teamBusInstalled,
              extraMcpServers,
            }) async {
              events.add('gate');
              return null;
            },
      );
      harness.runtime.onStart = () => events.add('start');
      final session = _mixedSession(protocol: AgentProtocol.acp);
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _job(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      expect(handled, isTrue);
      expect(events, ['gate', 'start']);
      expect(harness.tab.acpRuntimes['lead'], isNotNull);
    },
  );

  test(
    'attachMemberAcpRuntime marks the seat running and ready before start finishes',
    () async {
      final holdStart = Completer<void>();
      final harness = _Harness();
      harness.runtime.startHold = holdStart;
      final launcher = FakeMemberLauncher();
      final bus = TeamBus(launcher: launcher);
      bus.declareMember(
        AgentNode.test(memberId: 'lead', lifecycle: MemberLifecycle.declared),
      );
      harness.tab.teamBus = bus;

      final attach = harness.service.attachMemberAcpRuntime(
        _job(_mixedSession(protocol: AgentProtocol.acp), _mixedTeam(), _lead()),
        _mixedSession(protocol: AgentProtocol.acp),
        (team: _mixedTeam(), member: _lead(), cli: const AgentId('claude')),
      );

      await pumpEventQueue();

      expect(harness.materializer.ready, [('s1', 'lead')]);
      expect(bus.memberById('lead')!.lifecycle, MemberLifecycle.running);
      expect(harness.runtime.started, isFalse);

      holdStart.complete();
      expect(await attach, isTrue);
      expect(harness.runtime.started, isTrue);
    },
  );

  test('attachMemberAcpRuntime passes the shared skills root', () async {
    final harness = _Harness();
    final bus = TeamBus(launcher: FakeMemberLauncher());
    bus.declareMember(
      AgentNode.test(memberId: 'lead', lifecycle: MemberLifecycle.declared),
    );
    harness.tab.teamBus = bus;

    final attached = await harness.service.attachMemberAcpRuntime(
      _job(_mixedSession(protocol: AgentProtocol.acp), _mixedTeam(), _lead()),
      _mixedSession(protocol: AgentProtocol.acp),
      (team: _mixedTeam(), member: _lead(), cli: const AgentId('claude')),
    );

    expect(attached, isTrue);
    expect(harness.runtime.additionalDirectories, [
      harness.storage.context.skillsRoot,
    ]);
  });

  test(
    'attachMemberAcpRuntime throws when lifecycle gate fails and does not start',
    () async {
      final harness = _Harness(
        gate:
            ({
              required team,
              required member,
              required session,
              required sessionId,
              required teamBusInstalled,
              extraMcpServers,
            }) async => ConnectShellResult.failed,
      );
      final session = _mixedSession(protocol: AgentProtocol.acp);
      final team = _mixedTeam();
      final member = _lead();

      await expectLater(
        harness.service.attachMemberAcpRuntime(
          _job(session, team, member),
          session,
          (team: team, member: member, cli: const AgentId('claude')),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('ACP member lifecycle failed'),
          ),
        ),
      );
      expect(harness.tab.acpRuntimes, isEmpty);
      expect(harness.runtime.started, isFalse);
    },
  );

  test(
    'attachMemberAcpRuntime throws when lifecycle gate defers and does not start',
    () async {
      final harness = _Harness(
        gate:
            ({
              required team,
              required member,
              required session,
              required sessionId,
              required teamBusInstalled,
              extraMcpServers,
            }) async => ConnectShellResult.deferred,
      );
      final session = _mixedSession(protocol: AgentProtocol.acp);
      final team = _mixedTeam();
      final member = _lead();

      await expectLater(
        harness.service.attachMemberAcpRuntime(
          _job(session, team, member),
          session,
          (team: team, member: member, cli: const AgentId('claude')),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('ACP member lifecycle deferred'),
          ),
        ),
      );
      expect(harness.tab.acpRuntimes, isEmpty);
      expect(harness.runtime.started, isFalse);
    },
  );

  test('local marked ACP selects the package runtime owner', () async {
    final owner = _PackageRuntimeOwner();
    final harness = _Harness(packageRuntimeOwner: owner, injectRuntime: false);
    final session = _personalSession();

    final handled = await harness.service.attachAcpRuntime(
      _personalJob(session),
      session,
    );

    expect(handled, isTrue);
    expect(owner.currentRuntimeCalls, 1);
    expect(harness.runtime.started, isFalse);
    expect(harness.tab.acpRuntime, isNotNull);
  });

  test('a resumed seat restores its stored ACP mode and config', () async {
    final harness = _Harness();
    final session = _personalSession(
      cli: const AgentId('codebuddy'),
      acpMode: 'bypassPermissions',
      acpConfig: const {'thought_level': 'high'},
      launchState: AppSessionLaunchState.started,
    );

    final handled = await harness.service.attachAcpRuntime(
      _personalJob(session),
      session,
    );

    expect(handled, isTrue);
    final cubit = harness.tab.acpRuntime;
    expect(
      cubit?.sessionMode,
      'bypassPermissions',
      reason: 'a reconnect must not drop the stored mode',
    );
    expect(cubit?.sessionConfig, {'thought_level': 'high'});
  });

  test('local marked Codex ACP selects the package runtime owner', () async {
    final owner = _PackageRuntimeOwner();
    final harness = _Harness(packageRuntimeOwner: owner, injectRuntime: false);
    final session = _personalSession(cli: const AgentId('codex'));

    final handled = await harness.service.attachAcpRuntime(
      _personalJob(session),
      session,
    );

    expect(handled, isTrue);
    expect(owner.currentRuntimeCalls, 1);
    expect(harness.runtime.started, isFalse);
    expect(harness.tab.acpRuntime, isNotNull);
  });

  test('remaining local ACP agents select the package runtime owner', () async {
    const agentIds = [
      AgentId('antigravity'),
      AgentId('codebuddy'),
      AgentId('cursor'),
      AgentId('gemini'),
      AgentId('grok'),
      AgentId('opencode'),
      AgentId('qoder'),
      AgentId('qoder-cn'),
    ];
    for (final agentId in agentIds) {
      final owner = _PackageRuntimeOwner();
      final harness = _Harness(
        packageRuntimeOwner: owner,
        injectRuntime: false,
      );
      final session = _personalSession(cli: agentId);

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue, reason: agentId.value);
      expect(owner.currentRuntimeCalls, 1, reason: agentId.value);
      expect(harness.runtime.started, isFalse, reason: agentId.value);
      expect(harness.tab.acpRuntime, isNotNull, reason: agentId.value);
      await harness.tab.acpRuntime?.close();
    }
  });

  test('remote Codex ACP keeps the injected runtime transport', () async {
    final owner = _PackageRuntimeOwner();
    final harness = _Harness(
      packageRuntimeOwner: owner,
      launchTarget: RuntimeTarget.ssh('p1', label: 'host'),
      remoteStaging:
          ({
            required session,
            required workspace,
            required launchTarget,
          }) async => (
            launch: testSeatLaunch(
              plan: SeatLaunchConfig(
                env: const {'PATH': '/remote/bin'},
                resume: false,
                taskId: 's1',
                cliTeamName: '',
                memberConfigDir: '/remote/cfg/s1',
                resolvedRoots: const [],
              ),
              launchContext: CliLaunchContext(
                team: const TeamProfile(id: 't', name: 't'),
                member: const TeamMemberConfig(id: 's1', name: 's1'),
              ),
            ),
            warnings: const <SessionHomeWarning>[],
            remoteCliPath: '/remote/bin/codex',
          ),
      sshLaunchFactory: ({required session, required launchTarget}) => (
        profile: const SshProfile(
          id: 'p1',
          name: 'host',
          host: 'host',
          username: 'u',
          authType: SshAuthType.password,
        ),
        openChannel: (_) async => throw UnimplementedError(),
      ),
    );
    final session = _personalSession(cli: const AgentId('codex'));

    final handled = await harness.service.attachAcpRuntime(
      _personalJob(session),
      session,
    );

    expect(handled, isTrue);
    expect(owner.currentRuntimeCalls, 0);
    expect(harness.runtime.started, isTrue);
    expect(harness.runtime.executable, '/remote/bin/codex');
  });

  test(
    'remote package ACP selects package runtime with SSH transport',
    () async {
      final owner = _PackageRuntimeOwner();
      final harness = _Harness(
        packageRuntimeOwner: owner,
        injectRuntime: false,
        launchTarget: RuntimeTarget.ssh('p1', label: 'host'),
        remoteStaging:
            ({
              required session,
              required workspace,
              required launchTarget,
            }) async => (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {
                    'PATH': '/remote/bin',
                    'CLAUDE_CONFIG_DIR': '/remote/cfg/s1',
                  },
                  resume: false,
                  taskId: 's1',
                  cliTeamName: '',
                  memberConfigDir: '/remote/cfg/s1',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: const TeamProfile(id: 't', name: 't'),
                  member: const TeamMemberConfig(id: 's1', name: 's1'),
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: '/remote/bin/claude',
            ),
        sshLaunchFactory: ({required session, required launchTarget}) => (
          profile: const SshProfile(
            id: 'p1',
            name: 'host',
            host: 'host',
            username: 'u',
            authType: SshAuthType.password,
          ),
          openChannel: (_) async => throw UnimplementedError(),
        ),
      );
      final session = _personalSession();

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue);
      expect(owner.currentRuntimeCalls, 1);
      expect(harness.runtime.started, isFalse);
      expect(harness.tab.acpRuntime, isNotNull);
      await harness.tab.acpRuntime?.close();
    },
  );

  test(
    'remote ACP uses the injected runtime when the harness provides one',
    () async {
      final owner = _PackageRuntimeOwner();
      final harness = _Harness(
        packageRuntimeOwner: owner,
        launchTarget: RuntimeTarget.ssh('p1', label: 'host'),
        remoteStaging:
            ({
              required session,
              required workspace,
              required launchTarget,
            }) async => (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {
                    'PATH': '/remote/bin',
                    'CLAUDE_CONFIG_DIR': '/remote/cfg/s1',
                  },
                  resume: false,
                  taskId: 's1',
                  cliTeamName: '',
                  memberConfigDir: '/remote/cfg/s1',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: const TeamProfile(id: 't', name: 't'),
                  member: const TeamMemberConfig(id: 's1', name: 's1'),
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: '/remote/bin/claude',
            ),
        sshLaunchFactory: ({required session, required launchTarget}) => (
          profile: const SshProfile(
            id: 'p1',
            name: 'host',
            host: 'host',
            username: 'u',
            authType: SshAuthType.password,
          ),
          openChannel: (_) async => throw UnimplementedError(),
        ),
      );
      final session = _personalSession();

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue);
      expect(owner.currentRuntimeCalls, 0);
      expect(harness.runtime.started, isTrue);
    },
  );

  test(
    'attachAcpRuntime forwards session.acpPermission to cubit.start',
    () async {
      final harness = _Harness();
      final session = _personalSession(acpPermission: LaunchSecurityPolicy.ask);

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue);
      expect(harness.runtime.started, isTrue);
      expect(harness.runtime.permissionPolicy, LaunchSecurityPolicy.ask);
      expect(harness.tab.acpRuntime, isNotNull);
    },
  );

  test(
    'attachMemberAcpRuntime forwards the binding acpPermission to cubit.start',
    () async {
      final harness = _Harness();
      final session = _mixedSession(
        protocol: AgentProtocol.acp,
        acpPermission: LaunchSecurityPolicy.ask,
      );
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _job(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      expect(handled, isTrue);
      expect(harness.runtime.started, isTrue);
      expect(harness.runtime.permissionPolicy, LaunchSecurityPolicy.ask);
    },
  );

  test(
    'attachAcpRuntime routes a remote (ssh) personal session to remote staging values',
    () async {
      var sshLaunchBuilt = false;
      final harness = _Harness(
        launchTarget: RuntimeTarget.ssh('p1', label: 'host'),
        remoteStaging:
            ({
              required session,
              required workspace,
              required launchTarget,
            }) async => (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {
                    'PATH': '/remote/bin',
                    'CLAUDE_CONFIG_DIR': '/remote/cfg/s1',
                  },
                  resume: false,
                  taskId: 's1',
                  cliTeamName: '',
                  memberConfigDir: '/remote/cfg/s1',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: const TeamProfile(id: 't', name: 't'),
                  member: const TeamMemberConfig(id: 's1', name: 's1'),
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: '/remote/bin/claude',
            ),
        sshLaunchFactory: ({required session, required launchTarget}) {
          sshLaunchBuilt = true;
          return (
            profile: const SshProfile(
              id: 'p1',
              name: 'host',
              host: 'host',
              username: 'u',
              authType: SshAuthType.password,
            ),
            // The injected `acpRuntimeFactory` replaces the production
            // spawner, so this opener is never invoked.
            openChannel: (_) async => throw UnimplementedError(),
          );
        },
      );
      final session = _personalSession();

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue);
      expect(sshLaunchBuilt, isTrue);
      expect(harness.runtime.started, isTrue);
      expect(harness.runtime.executable, '/remote/bin/claude');
      expect(harness.runtime.sessionToolDir, '/remote/cfg/s1');
      expect(harness.runtime.baseEnv['PATH'], '/remote/bin');
      expect(harness.runtime.baseEnv['CLAUDE_CONFIG_DIR'], '/remote/cfg/s1');
    },
  );

  test(
    'attachMemberAcpRuntime builds an SSH launch for a remote ACP member',
    () async {
      var sshLaunchBuilt = false;
      final harness = _Harness(
        sshLaunchFactory: ({required session, required launchTarget}) {
          sshLaunchBuilt = true;
          return (
            profile: const SshProfile(
              id: 'p1',
              name: 'host',
              host: 'host',
              username: 'u',
              authType: SshAuthType.password,
            ),
            // The injected acpRuntimeFactory replaces the production spawner,
            // so this opener is never invoked.
            openChannel: (_) async => throw UnimplementedError(),
          );
        },
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 'team-1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'lead',
            taskId: 'task-lead',
            cli: AgentId('claude'),
            protocol: AgentProtocol.acp,
          ),
        ],
        memberTargets: const {'lead': 'ssh:p1'},
        createdAt: 1,
      );
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _job(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('claude')),
      );

      expect(handled, isTrue);
      expect(sshLaunchBuilt, isTrue);
      expect(harness.tab.acpRuntimes.keys, contains('lead'));
      expect(harness.runtime.started, isTrue);
      // The member spawns the CLI staged on the remote work plane, never the
      // desktop path, and the desktop PATH is not injected into the seat env.
      expect(harness.runtime.executable, '/remote/bin/claude');
      expect(
        harness.runtime.baseEnv['PATH'],
        isNot(Platform.environment['PATH']),
      );
    },
  );

  test('remote mixed ACP seat binds the remote bus', () async {
    final gateway = _FakeAgentStatusGateway()..sessionRegistered = true;
    final busSetup = _RecordingRemoteBusSetup();
    final harness = _Harness(
      extra: null,
      gateway: gateway,
      remoteBusSetup: busSetup,
      sshLaunchFactory: ({required session, required launchTarget}) => (
        profile: const SshProfile(
          id: 'p1',
          name: 'host',
          host: 'host',
          username: 'u',
          authType: SshAuthType.password,
        ),
        openChannel: (_) async => throw UnimplementedError(),
      ),
    );
    harness.tab.teamBus = TeamBus(launcher: FakeMemberLauncher());
    harness.tab.attachSshSession('lead', _FakeMemberSshSession());
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      sessionTeam: 'team-1',
      members: [
        SessionMemberBinding(
          rosterMemberId: 'lead',
          taskId: 'task-lead',
          cli: AgentId('claude'),
          protocol: AgentProtocol.acp,
        ),
      ],
      memberTargets: const {'lead': 'ssh:p1'},
      createdAt: 1,
    );
    final team = _mixedTeam();
    final member = _lead();

    final handled = await harness.service.attachMemberAcpRuntime(
      _job(session, team, member),
      session,
      (team: team, member: member, cli: const AgentId('claude')),
    );

    expect(handled, isTrue);
    expect(busSetup.calls, 1);
    expect(harness.runtime.mcpServers, isNotEmpty);
  });

  test(
    'attachMemberAcpRuntime fails loudly when a remote seat has no staged CLI',
    () async {
      final harness = _Harness(
        prepareTeamRemoteCliPath: '',
        sshLaunchFactory: ({required session, required launchTarget}) => (
          profile: const SshProfile(
            id: 'p1',
            name: 'host',
            host: 'host',
            username: 'u',
            authType: SshAuthType.password,
          ),
          openChannel: (_) async => throw UnimplementedError(),
        ),
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        sessionTeam: 'team-1',
        members: [
          SessionMemberBinding(
            rosterMemberId: 'lead',
            taskId: 'task-lead',
            cli: AgentId('claude'),
            protocol: AgentProtocol.acp,
          ),
        ],
        memberTargets: const {'lead': 'ssh:p1'},
        createdAt: 1,
      );
      final team = _mixedTeam();
      final member = _lead();

      await expectLater(
        harness.service.attachMemberAcpRuntime(
          _job(session, team, member),
          session,
          (team: team, member: member, cli: const AgentId('claude')),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('remote CLI path'),
          ),
        ),
      );
      expect(harness.runtime.started, isFalse);
    },
  );

  test(
    'production SSH launch keys member sessions by roster member id',
    () async {
      final tabStore = ChatTabStore(storage: fakeHomeStorage())
        ..setActiveWorkspaceId('w1');
      final tab = ChatTab(
        info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
        cliTeamName: '',
      );
      tabStore.registerSession(tab);
      const profile = SshProfile(
        id: 'p1',
        name: 'host',
        host: 'host',
        username: 'u',
        authType: SshAuthType.password,
      );
      final clientFactory = DirectSshClientFactory(
        credentialStore: InMemorySshCredentialStore(),
        knownHostRepository: InMemorySshKnownHostRepository(),
        connector: (profile, {timeout = const Duration(seconds: 10)}) async =>
            _FailingExecClient(),
      );
      final host = _Host(
        tabStore,
        _RecordingMaterializer(tabStore: tabStore),
        RuntimeTarget.local(),
        shellFactory: _SshShellFactory(
          profile: profile,
          clientFactory: clientFactory,
        ),
      );
      final attach = AcpRuntimeAttach(
        host: host,
        storage: fakeHomeStorage(),
        workspaceById: (_) => null,
        launchWorkTarget: (session, {memberId}) =>
            RuntimeTarget.ssh('p1', label: 'host'),
      );
      final target = RuntimeTarget.ssh('p1', label: 'host');
      final session = _mixedSession(protocol: AgentProtocol.acp);

      // The fake client cannot build a real `SSHSession`, so `openChannel`
      // fails after the member session is registered. That is enough: the key
      // decision happens before the exec channel is opened.
      Future<void> openChannel(String? memberId) async {
        final launch = attach.productionSshLaunch(
          session: session,
          launchTarget: target,
          memberId: memberId,
        );
        expect(launch.profile, profile);
        await expectLater(
          launch.openChannel('/remote/bin/claude'),
          throwsA(isA<StateError>()),
        );
      }

      await openChannel('lead');
      await openChannel('builder');
      await openChannel(null);

      expect(
        tab.sshSessions.keys.toSet(),
        {'lead', 'builder', 's1'},
        reason:
            'team seats are keyed by member id; personal falls back to the '
            'session id',
      );
    },
  );

  test(
    'attachAcpRuntime wires the question bridge for a local personal seat',
    () async {
      final gateway = _FakeAgentStatusGateway();
      final lookup = _FakeSeatLookup();
      final harness = _Harness(gateway: gateway, seatLookup: lookup);
      final session = _personalSession(cli: const AgentId('opencode'));

      final handled = await harness.service.attachAcpRuntime(
        _personalJob(session),
        session,
      );

      expect(handled, isTrue);
      expect(gateway.ensureStartedCalls, 1);
      expect(gateway.registeredSessions, ['s1']);
      expect(lookup.registeredSeats.single.sessionId, 's1');
      expect(lookup.registeredSeats.single.memberId, 's1');
      expect(lookup.registeredSeats.single.cli, const AgentId('opencode'));
      expect(harness.runtime.baseEnv[opencodeEnableQuestionToolEnvKey], 'true');
    },
  );

  test('attachAcpRuntime stages app-owned MCP (catalog + session SSH) for a '
      'personal seat', () async {
    final gateway = _FakeAgentStatusGateway();
    final harness = _Harness(
      gateway: gateway,
      // ACP preflights the local working directory before launching.
      storage: fakeHomeStorage(
        filesystem: InMemoryFilesystem()..directories.add('/local'),
      ),
    );
    final session = _personalSession(cli: const AgentId('opencode'));
    final workspace = Workspace(
      workspaceId: 'w1',
      createdAt: 1,
      folders: const [
        WorkspaceFolder(
          path: '/local',
          targetId: WorkspaceFolder.localTargetId,
        ),
        WorkspaceFolder(path: '/home', targetId: 'ssh:home'),
      ],
    );

    final handled = await harness.service.attachAcpRuntime(
      _personalJob(session, workspace: workspace),
      session,
    );

    expect(handled, isTrue);
    final names = harness.runtime.mcpServers.map((s) => s.name).toSet();
    expect(names, contains('teampilot'));
    expect(names, contains('ssh'));
  });

  test(
    'attachAcpRuntime keeps the question tool off when no responder is wired',
    () async {
      final harness = _Harness();
      final session = _personalSession(cli: const AgentId('opencode'));

      await harness.service.attachAcpRuntime(_personalJob(session), session);

      expect(
        harness.runtime.baseEnv.containsKey(opencodeEnableQuestionToolEnvKey),
        isFalse,
      );
    },
  );

  test(
    'attachAcpRuntime skips the question bridge for a remote seat',
    () async {
      final gateway = _FakeAgentStatusGateway();
      final harness = _Harness(
        gateway: gateway,
        launchTarget: RuntimeTarget.ssh('p1', label: 'host'),
        remoteStaging:
            ({
              required session,
              required workspace,
              required launchTarget,
            }) async => (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {'PATH': '/remote/bin'},
                  resume: false,
                  taskId: 's1',
                  cliTeamName: '',
                  memberConfigDir: '/remote/cfg/s1',
                  resolvedRoots: const [],
                ),
                launchContext: const CliLaunchContext(
                  team: TeamProfile(id: 't', name: 't'),
                  member: TeamMemberConfig(id: 's1', name: 's1'),
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: '/remote/bin/claude',
            ),
        sshLaunchFactory: ({required session, required launchTarget}) => (
          profile: const SshProfile(
            id: 'p1',
            name: 'host',
            host: 'host',
            username: 'u',
            authType: SshAuthType.password,
          ),
          openChannel: (_) async => throw UnimplementedError(),
        ),
      );
      final session = _personalSession(cli: const AgentId('opencode'));

      await harness.service.attachAcpRuntime(_personalJob(session), session);

      expect(gateway.ensureStartedCalls, 0);
      expect(gateway.registeredSessions, isEmpty);
      expect(
        harness.runtime.baseEnv.containsKey(opencodeEnableQuestionToolEnvKey),
        isFalse,
      );
    },
  );

  test(
    'attachMemberAcpRuntime forwards a question-only endpoint to staging',
    () async {
      final gateway = _FakeAgentStatusGateway();
      final lookup = _FakeSeatLookup();
      MemberAgentStatusEndpoint? seen;
      final harness = _Harness(
        gateway: gateway,
        seatLookup: lookup,
        onTeamAgentStatus: (endpoint) => seen = endpoint,
      );
      final session = _mixedSession(protocol: AgentProtocol.acp);
      final team = _mixedTeam();
      final member = _lead();

      final handled = await harness.service.attachMemberAcpRuntime(
        _job(session, team, member),
        session,
        (team: team, member: member, cli: const AgentId('opencode')),
      );

      expect(handled, isTrue);
      expect(gateway.ensureStartedCalls, 1);
      expect(gateway.registeredSessions, ['s1']);
      expect(lookup.registeredSeats.single.sessionId, 's1');
      expect(lookup.registeredSeats.single.memberId, 'lead');
      expect(lookup.registeredSeats.single.cli, const AgentId('opencode'));
      expect(seen, isNotNull);
      expect(seen!.questionsOnly, isTrue);
      expect(seen!.sessionId, 's1');
      expect(harness.runtime.baseEnv[opencodeEnableQuestionToolEnvKey], 'true');
    },
  );
}

class _FakeAgentStatusGateway implements TeammateBusMcpGatewayPort {
  int ensureStartedCalls = 0;
  bool sessionRegistered = false;
  final registeredSessions = <String>[];

  @override
  bool isSessionRegistered(String sessionId) => sessionRegistered;

  @override
  Future<void> ensureStarted() async {
    ensureStartedCalls++;
  }

  @override
  Uri get agentStatusEndpoint => Uri.parse('http://127.0.0.1:9/agent-status');

  @override
  Uri get mcpEndpoint => Uri.parse('http://127.0.0.1:9/mcp');

  @override
  Uri get catalogMcpEndpoint => Uri.parse('http://127.0.0.1:9/catalog/mcp');

  @override
  Uri get teamComposerMcpEndpoint =>
      Uri.parse('http://127.0.0.1:9/team-composer/mcp');

  @override
  Uri get sessionSshMcpEndpoint => Uri.parse('http://127.0.0.1:9/ssh/mcp');

  @override
  Uri get idleEndpoint => Uri.parse('http://127.0.0.1:9/idle');

  @override
  int get httpPort => 9;

  @override
  int get rawSocketPort => 10;

  @override
  String registerAgentStatusSession({
    required String sessionId,
    String? token,
  }) {
    registeredSessions.add(sessionId);
    return 'status-token-$sessionId';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSeatLookup implements AgentStatusSeatLookupPort {
  final registeredSeats =
      <
        ({String sessionId, String memberId, AgentId cli, bool skipPermissions})
      >[];

  @override
  void registerSeat({
    required String sessionId,
    required String memberId,
    required AgentId cli,
    required bool skipPermissions,
  }) {
    registeredSeats.add((
      sessionId: sessionId,
      memberId: memberId,
      cli: cli,
      skipPermissions: skipPermissions,
    ));
  }

  @override
  void unregisterSeat({required String sessionId, required String memberId}) {}

  @override
  void clearSession(String sessionId) {}
}

final class _PackageRuntimeOwner implements PackageAcpRuntimeOwner {
  int currentRuntimeCalls = 0;

  @override
  Future<ComposedAgentRuntime> currentRuntime() async {
    currentRuntimeCalls++;
    throw StateError('package ACP runtime selected');
  }

  @override
  void registerAcpPlan(
    contracts.LaunchPlan plan,
    EnvironmentRevision environment,
    AcpConnectionOptions options,
  ) => throw StateError('unexpected register');

  @override
  void unregisterAcpPlan(String planDigest, EnvironmentRevision environment) =>
      throw StateError('unexpected unregister');
}

class _Harness {
  _Harness({
    this.extra = const {
      'teammate-bus': {'type': 'http', 'url': 'http://127.0.0.1:9/mcp'},
    },
    this.gate,
    this.prepareTeamRemoteCliPath = '/remote/bin/claude',
    RuntimeTarget? launchTarget,
    this.remoteStaging,
    this.sshLaunchFactory,
    this.gateway,
    this.seatLookup,
    this.remoteBusSetup,
    this.onTeamAgentStatus,
    HomeStorage? storage,
    this.packageRuntimeOwner,
    this.injectRuntime = true,
  }) : launchTarget = launchTarget ?? RuntimeTarget.local(),
       storage = storage ?? fakeHomeStorage() {
    tabStore.setActiveWorkspaceId('w1');
    tabStore.registerSession(tab);
    materializer = _RecordingMaterializer(tabStore: tabStore);
    service = SessionLaunchService(
      _Host(
        tabStore,
        materializer,
        this.launchTarget,
        gateway: gateway,
        seatLookup: seatLookup,
        remoteBusSetup: remoteBusSetup,
      ),
      storage: this.storage,
      packageRuntimeOwner: packageRuntimeOwner,
      acpRuntimeFactory: injectRuntime
          ? ({required logger, required tool}) => runtime
          : null,
      prepareAcpContribution: (session, workspace) async => const {},
      prepareAcpTeamConnect:
          ({
            required session,
            required team,
            required member,
            required workspace,
            required launchTarget,
            required workingDirectory,
            extraMcpServers,
            agentStatus,
          }) async {
            onTeamAgentStatus?.call(agentStatus);
            return (
              launch: testSeatLaunch(
                plan: SeatLaunchConfig(
                  env: const {'ACP_TEAM_STAGING': 'mixed-lead'},
                  resume: false,
                  taskId: member.id,
                  cliTeamName: team.name,
                  memberConfigDir: '/runtime/s1/claude',
                  resolvedRoots: const [],
                ),
                launchContext: CliLaunchContext(
                  team: team,
                  member: member,
                  workingDirectory: workingDirectory,
                ),
              ),
              warnings: const <SessionHomeWarning>[],
              remoteCliPath: prepareTeamRemoteCliPath,
            );
          },
      acpMemberExtraMcp: extra == null
          ? null
          : ({required session, required member}) => extra!,
      acpMemberLifecycleGate: gate,
      prepareAcpRemoteStaging: remoteStaging,
      prepareAcpSshLaunch: sshLaunchFactory,
    );
  }

  final Map<String, Map<String, Object?>>? extra;
  final AcpMemberLifecycleGate? gate;
  final String prepareTeamRemoteCliPath;
  final RuntimeTarget launchTarget;
  final HomeStorage storage;
  final AcpRemoteStagingBuilder? remoteStaging;
  final AcpSshLaunchFactory? sshLaunchFactory;
  final TeammateBusMcpGatewayPort? gateway;
  final AgentStatusSeatLookupPort? seatLookup;
  final RemoteMemberBusSetupPort? remoteBusSetup;
  final void Function(MemberAgentStatusEndpoint? endpoint)? onTeamAgentStatus;
  final PackageAcpRuntimeOwner? packageRuntimeOwner;
  final bool injectRuntime;
  final runtime = _RecordingAcpRuntime();
  late final _RecordingMaterializer materializer;
  final tabStore = ChatTabStore(storage: fakeHomeStorage());
  final tab = ChatTab(
    info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
    cliTeamName: '',
  );
  late final SessionLaunchService service;
}

TeamProfile _mixedTeam() => const TeamProfile(
  id: 'team-1',
  name: 'Team',
  teamMode: TeamMode.mixed,
  members: [TeamMemberConfig(id: 'lead', name: 'Lead')],
);

TeamMemberConfig _lead() =>
    const TeamMemberConfig(id: 'lead', name: 'Lead', cli: AgentId('claude'));

AppSession _mixedSession({
  required AgentProtocol protocol,
  LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
}) => AppSession(
  sessionId: 's1',
  workspaceId: 'w1',
  sessionTeam: 'team-1',
  members: [
    SessionMemberBinding(
      rosterMemberId: 'lead',
      taskId: 'task-lead',
      cli: AgentId('claude'),
      protocol: protocol,
      acpPermission: acpPermission,
    ),
  ],
  memberTargets: const {'lead': 'local'},
  createdAt: 1,
);

AppSession _personalSession({
  LaunchSecurityPolicy acpPermission = LaunchSecurityPolicy.fullAccess,
  AgentId cli = const AgentId('claude'),
  String acpMode = '',
  Map<String, String> acpConfig = const {},
  AppSessionLaunchState launchState = AppSessionLaunchState.created,
}) => AppSession(
  sessionId: 's1',
  workspaceId: 'w1',
  cli: cli,
  protocol: AgentProtocol.acp,
  acpPermission: acpPermission,
  acpMode: acpMode,
  acpConfig: acpConfig,
  launchState: launchState,
  createdAt: 1,
);

SessionConnectJob _personalJob(AppSession session, {Workspace? workspace}) {
  final resolved = workspace ?? Workspace(workspaceId: 'w1', createdAt: 1);
  return SessionConnectJob(
    session: session,
    request: SessionOpenRequest(session: session, workspace: resolved),
    generation: 1,
    workspace: resolved,
    reason: LaunchReason.create,
  );
}

SessionConnectJob _job(
  AppSession session,
  TeamProfile team,
  TeamMemberConfig member,
) {
  final workspace = Workspace(workspaceId: 'w1', createdAt: 1);
  return SessionConnectJob(
    session: session,
    request: SessionOpenRequest(
      session: session,
      workspace: workspace,
      team: team,
      member: member,
    ),
    generation: 1,
    workspace: workspace,
    team: team,
    member: member,
    reason: LaunchReason.create,
  );
}

class _FakeLifecycle implements SessionLifecycleService {
  _FakeLifecycle(this._target);

  final RuntimeTarget _target;

  @override
  RuntimeTarget launchWorkTarget(
    WorkspaceLaunchContext ctx, {
    String? memberId,
  }) => _target;

  @override
  Future<RuntimeContext> resolveWorkContextForTargetId(String targetId) async =>
      RuntimeContext(
        target: _target,
        filesystem: InMemoryFilesystem(),
        home: '/home',
        cwd: '/home',
        appDataRoot: '/app',
        paths: AppPaths('/app'),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host implements SessionLaunchHost {
  _Host(
    this.tabStore,
    this.memberMaterializer,
    this._launchTarget, {
    this.gateway,
    this.seatLookup,
    this.remoteBusSetup,
    ChatSessionShellFactory? shellFactory,
  }) : _shellFactory = shellFactory;

  final ChatSessionShellFactory? _shellFactory;

  @override
  final ChatTabStore tabStore;

  @override
  final TabMemberMaterializer memberMaterializer;

  final RuntimeTarget _launchTarget;

  final TeammateBusMcpGatewayPort? gateway;

  @override
  final RemoteMemberBusSetupPort? remoteBusSetup;

  @override
  TeammateBusMcpGatewayPort get teammateBusMcpGateway =>
      gateway ??
      (throw UnsupportedError('teammateBusMcpGateway not configured in test'));

  @override
  AgentStatusSeatLookupPort? get agentStatusSeatLookup => seatLookup;

  final AgentStatusSeatLookupPort? seatLookup;

  @override
  SessionLifecycleService get lifecycle => _FakeLifecycle(_launchTarget);

  @override
  bool get isClosed => false;

  @override
  ChatSessionShellFactory get shellFactory =>
      _shellFactory ??
      ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => '/usr/bin/claude',
      );

  @override
  AgentCapabilityCatalog get cliRegistry => AgentCatalog.instance;

  @override
  ChatDataSnapshot stateSnapshot() => const ChatDataSnapshot(
    workspaces: [],
    sessions: [],
    visibleWorkspaces: [],
    visibleSessions: [],
  );

  @override
  void updateTabRunning(String tabId) {}

  @override
  void finishSessionConnect(String sessionId) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter || invocation.isSetter) return null;
    return super.noSuchMethod(invocation);
  }

  @override
  AgentExecutionCapabilities get executionCapabilities =>
      AgentCatalog.instance.executionCapabilities;
}

class _NoopConnector implements MemberConnector {
  @override
  void scheduleMemberConnect(
    TeamProfile team,
    TeamMemberConfig member,
    String sessionId, {
    bool selectMember = true,
  }) {}
}

class _RecordingMaterializer extends TabMemberMaterializer {
  _RecordingMaterializer({required ChatTabStore tabStore})
    : super(
        runtime: TabSessionRuntimeCoordinator(
          tabStore: tabStore,
          shellFactory: ChatSessionShellFactory(
            executionCapabilities: AgentCatalog.instance.executionCapabilities,
            executableResolver: () => 'true',
          ),
          globalPresets: () => const [],
          activeTeam: () => null,
          isClosed: () => false,
        ),
        tabStore: tabStore,
        connector: _NoopConnector(),
        activeTeam: () => null,
        isClosed: () => false,
        isMixedBusRegistered: (_) => true,
        isMemberConnectOwnedElsewhere: (_, __) => false,
      );

  final ready = <(String, String)>[];

  @override
  void markMemberReady(String sessionId, String memberId) {
    ready.add((sessionId, memberId));
    super.markMemberReady(sessionId, memberId);
  }
}

class _RecordingAcpRuntime implements AcpSessionRuntimeApi {
  var started = false;
  String? executable;
  String? sessionToolDir;
  Map<String, String> baseEnv = const {};
  List<acpd.McpServer> mcpServers = const [];
  LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess;
  List<String> additionalDirectories = const [];
  void Function()? onStart;
  Completer<void>? startHold;

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
    onStart?.call();
    final hold = startHold;
    if (hold != null) await hold.future;
    started = true;
    this.executable = executable;
    this.sessionToolDir = sessionToolDir;
    this.baseEnv = baseEnv;
    this.mcpServers = mcpServers;
    this.permissionPolicy = permissionPolicy;
    this.additionalDirectories = additionalDirectories;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    permissionPolicy = policy;
  }

  @override
  bool get isStarted => started;

  @override
  String get sessionId => 'acp-session-1';

  @override
  Future<void> prompt(String text) async {}

  @override
  Stream<AcpSessionUpdate> get updates => const Stream.empty();

  @override
  Stream<AgentPermissionRequest> get permissionRequests => const Stream.empty();

  @override
  Stream<AcpPendingClientRequest> get clientRequests => const Stream.empty();

  @override
  AcpAuthNotice? get lastAuthNotice => null;

  @override
  Future<int>? get agentProcessExitCode => null;

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async => reply;

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {}

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {}

  @override
  void cancel() {}

  @override
  Future<void> close() async {}
}

/// Shell factory whose factory carries an SSH client factory and profile, so
/// `AcpRuntimeAttach.productionSshLaunch` can run for real.
class _SshShellFactory extends ChatSessionShellFactory {
  _SshShellFactory({required this.profile, SshClientFactory? clientFactory})
    : _clientFactory = clientFactory,
      super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => '/usr/bin/claude',
      );

  final SshProfile profile;
  final SshClientFactory? _clientFactory;

  @override
  SshClientFactory? get sshClientFactory => _clientFactory;

  @override
  SshProfile? profileFor(RuntimeTarget target) => profile;
}

/// Authenticates instantly and fails on `execute`, which is enough to observe
/// the per-seat key written before the exec channel opens.
class _FailingExecClient extends SSHClient {
  _FailingExecClient() : super(_FakeSSHSocket(), username: 'test');

  @override
  Future<void> get authenticated => Future.value();

  @override
  Future<void> ping() async {}

  @override
  Future<SSHSession> execute(
    String command, {
    Map<String, String>? environment,
    SSHPtyConfig? pty,
    SSHX11Config? x11,
  }) async {
    throw StateError('fake exec channel');
  }
}

class _FakeSSHSocket implements SSHSocket {
  final _inputController = StreamController<Uint8List>();
  final _doneCompleter = Completer<void>();

  @override
  Stream<Uint8List> get stream => _inputController.stream;

  @override
  StreamSink<List<int>> get sink => _NoopSink();

  @override
  Future<void> get done => _doneCompleter.future;

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    await _inputController.close();
  }

  @override
  void destroy() {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    unawaited(_inputController.close());
  }
}

class _NoopSink implements StreamSink<List<int>> {
  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}

class _RecordingRemoteBusSetup implements RemoteMemberBusSetupPort {
  int calls = 0;

  @override
  Future<RemoteBusBinding> mountAndBindMixed({
    required ChatTab tab,
    required String memberId,
    required AgentId cli,
    required SshMemberSession memberSession,
    required TeammateBusMcpGatewayPort gateway,
    required Filesystem storageFs,
    required String arch,
  }) async {
    calls++;
    return const RemoteBusBinding(
      token: 'token',
      idleHttpTunnelPort: 4567,
      mcpRawTunnelPort: 4568,
      mcpRelayArgv: ['/usr/local/bin/teammate-bus-relay', '4568'],
      mcpHttpTunnelPort: 4567,
    );
  }

  @override
  Future<RemoteBusBinding> mountAndBindStatusOnly({
    required ChatTab tab,
    required String memberId,
    required SshMemberSession memberSession,
    required TeammateBusMcpGatewayPort gateway,
    required Filesystem storageFs,
    required String arch,
    required String token,
  }) async => throw UnimplementedError();
}

class _FakeMemberSshSession implements SshMemberSession {
  @override
  Future<String> run(String command) async =>
      command == 'uname -m' ? 'x86_64' : '';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
