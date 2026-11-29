import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/services/remote/remote_cli_requirements.dart';

void main() {
  test('remoteCliRequirementsForPlacement includes termux machine', () {
    const termuxTarget = RuntimeTarget(
      id: 'termux:default',
      label: 'Termux',
      kind: RuntimeKind.termux,
      sshProfileId: 'termux',
    );
    final team = TeamProfile(
      id: 'team-1',
      name: 'Team',
      cli: AgentId('claude'),
      members: const [TeamMemberConfig(id: 'dev', name: 'Dev')],
      createdAt: 1,
    );
    final workspace = Workspace(
      workspaceId: 'ws-1',
      folders: const [
        WorkspaceFolder(path: '/data', targetId: 'termux:default'),
      ],
      createdAt: 1,
    );
    final requirements = remoteCliRequirementsForPlacement(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      workspace: workspace,
      team: team,
      placement: const {
        'termux:default': {'dev': 1},
      },
      globalPresets: const <CliPreset>[],
      selectableTargets: const [termuxTarget],
    );
    expect(requirements, hasLength(1));
    expect(requirements.single.target.id, 'termux:default');
    expect(requirements.single.cli.value, const AgentId('claude').value);
  });
}
