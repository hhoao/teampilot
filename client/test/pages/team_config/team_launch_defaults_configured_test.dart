import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/pages/team_config/team_config_helpers.dart';

void main() {
  const codexPreset = CliPreset(
    id: 'preset-codex',
    name: 'Codex Default',
    cli: AgentId('codex'),
    provider: 'openai-official',
    model: 'gpt-5.4',
    effort: '',
    createdAt: 0,
    updatedAt: 0,
  );

  test(
    'teamLaunchDefaultsConfigured accepts mixed-team preset for non-default CLI',
    () {
      const team = TeamProfile(
        id: 'team',
        name: 'Mixed',
        teamMode: TeamMode.mixed,
        cli: AgentId('claude'),
        activePresetId: 'preset-codex',
      );

      expect(
        teamLaunchDefaultsConfigured(
          team: team,
          presets: const [codexPreset],
          catalogCli: const AgentId('claude'),
        ),
        isTrue,
      );
    },
  );

  test('teamLaunchDefaultsConfigured still requires preset to exist', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Mixed',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      activePresetId: 'missing',
    );

    expect(
      teamLaunchDefaultsConfigured(
        team: team,
        presets: const [codexPreset],
        catalogCli: const AgentId('claude'),
      ),
      isFalse,
    );
  });
}
