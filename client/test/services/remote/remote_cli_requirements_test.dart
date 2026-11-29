import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/cli_binary_kind.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/remote/remote_cli_requirements.dart';

void main() {
  final executionCapabilities = AgentCatalog.instance.executionCapabilities;
  const sshTarget = RuntimeTarget(
    id: 'ssh:host-a',
    label: 'Build host',
    kind: RuntimeKind.ssh,
    sshProfileId: 'host-a',
  );
  final localTarget = RuntimeTarget.local();

  final workspace = Workspace(
    workspaceId: 'ws-1',
    folders: [
      const WorkspaceFolder(path: '/local'),
      const WorkspaceFolder(path: '/remote', targetId: 'ssh:host-a'),
    ],
    createdAt: 1,
  );

  final team = TeamProfile(
    id: 'team-1',
    name: 'Team',
    cli: AgentId('codex'),
    members: const [
      TeamMemberConfig(id: 'team-lead', name: 'Lead'),
      TeamMemberConfig(id: 'dev', name: 'Dev'),
    ],
    createdAt: 1,
  );

  test('collects distinct SSH target × CLI pairs from placement', () {
    final requirements = remoteCliRequirementsForPlacement(
      executionCapabilities: executionCapabilities,
      workspace: workspace,
      team: team,
      placement: {
        'ssh:host-a': {'dev': 1},
        'local': {'team-lead': 1},
      },
      globalPresets: const [],
      selectableTargets: [localTarget, sshTarget],
    );

    expect(requirements, hasLength(1));
    expect(requirements.single.target.id, 'ssh:host-a');
    expect(requirements.single.cli.value, const AgentId('codex').value);
    expect(requirements.single.hostLabel, 'Build host');
  });

  test('ignores SSH targets not in selectableTargets', () {
    final requirements = remoteCliRequirementsForPlacement(
      executionCapabilities: executionCapabilities,
      workspace: workspace,
      team: team,
      placement: {
        'ssh:host-a': {'dev': 1},
      },
      globalPresets: const [],
      selectableTargets: [localTarget],
    );

    expect(requirements, isEmpty);
  });

  test('adds adapter requirements for ACP team seats', () {
    final acpTeam = TeamProfile(
      id: 'team-acp',
      name: 'Team',
      cli: AgentId('claude'),
      members: [
        TeamMemberConfig(id: 'team-lead', name: 'Lead', cli: AgentId('claude')),
      ],
      createdAt: 1,
    );
    final requirements = remoteCliRequirementsForPlacement(
      executionCapabilities: executionCapabilities,
      workspace: workspace,
      team: acpTeam,
      placement: {
        'ssh:host-a': {'team-lead': 1},
      },
      globalPresets: const [],
      selectableTargets: [localTarget, sshTarget],
      acpSeed: (cli) => cli.value == 'claude',
    );

    expect(requirements.map((r) => r.kind), [
      CliBinaryKind.cli,
      CliBinaryKind.adapter,
    ]);
  });

  test('dedupes same target and CLI', () {
    final requirements = remoteCliRequirementsForPlacement(
      executionCapabilities: executionCapabilities,
      workspace: workspace,
      team: team,
      placement: {
        'ssh:host-a': {'dev': 2},
      },
      globalPresets: const [],
      selectableTargets: [localTarget, sshTarget],
    );

    expect(requirements, hasLength(1));
  });

  group('sshTargetForProjectFolder', () {
    test('SSH home + local folder returns home ssh target', () {
      final home = RuntimeTarget.ssh('host-a', label: 'Build host');
      final ws = Workspace(
        workspaceId: 'ws',
        folders: const [WorkspaceFolder(path: '/local')],
        createdAt: 1,
      );
      final target = sshTargetForProjectFolder(
        workspace: ws,
        projectFolderPath: '/local',
        selectableTargets: [home],
        home: home,
        usesPosixPaths: false,
      );
      expect(target?.id, 'ssh:host-a');
    });
  });

  group('remoteCliRequirementsForSimpleLaunch', () {
    final localHome = RuntimeTarget.local();

    test('returns requirement for SSH project folder', () {
      final requirements = remoteCliRequirementsForSimpleLaunch(
        executionCapabilities: executionCapabilities,
        workspace: workspace,
        projectFolderPath: '/remote',
        cli: const AgentId('codex'),
        selectableTargets: [localTarget, sshTarget],
        home: localHome,
        usesPosixPaths: false,
      );

      expect(requirements, hasLength(1));
      expect(requirements.single.target.id, 'ssh:host-a');
      expect(requirements.single.cli.value, const AgentId('codex').value);
    });

    test('returns empty for local project folder', () {
      final requirements = remoteCliRequirementsForSimpleLaunch(
        executionCapabilities: executionCapabilities,
        workspace: workspace,
        projectFolderPath: '/local',
        cli: const AgentId('codex'),
        selectableTargets: [localTarget, sshTarget],
        home: localHome,
        usesPosixPaths: false,
      );

      expect(requirements, isEmpty);
    });

    test('appends an adapter requirement when ACP is requested', () {
      final requirements = remoteCliRequirementsForSimpleLaunch(
        executionCapabilities: executionCapabilities,
        workspace: workspace,
        projectFolderPath: '/remote',
        cli: const AgentId('claude'),
        requestedAcp: true,
        selectableTargets: [localTarget, sshTarget],
        home: localHome,
        usesPosixPaths: false,
      );

      expect(requirements, hasLength(2));
      expect(requirements[0].kind, CliBinaryKind.cli);
      expect(requirements[1].kind, CliBinaryKind.adapter);
      expect(requirements[1].cli.value, const AgentId('claude').value);
      expect(requirements.map((r) => r.cacheKey).toSet(), hasLength(2));
    });

    test('omits the adapter requirement for a CLI without one', () {
      final requirements = remoteCliRequirementsForSimpleLaunch(
        executionCapabilities: executionCapabilities,
        workspace: workspace,
        projectFolderPath: '/remote',
        cli: const AgentId('cursor'),
        requestedAcp: true,
        selectableTargets: [localTarget, sshTarget],
        home: localHome,
        usesPosixPaths: false,
      );

      expect(requirements, hasLength(1));
      expect(requirements.single.kind, CliBinaryKind.cli);
    });
  });
}
