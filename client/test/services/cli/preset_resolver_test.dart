import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/preset_resolver.dart';

void main() {
  const claudePreset = CliPreset(
    id: 'preset-claude',
    name: 'Claude Default',
    cli: AgentId('claude'),
    provider: 'deepseek',
    model: 'deepseek-v4-pro',
    effort: 'high',
    createdAt: 0,
    updatedAt: 0,
  );

  const cursorPreset = CliPreset(
    id: 'preset-cursor',
    name: 'Cursor',
    cli: AgentId('cursor'),
    provider: 'cursor-account',
    model: 'composer-2.5',
    createdAt: 0,
    updatedAt: 0,
  );

  test('resolveTeamLaunchBundle reads team custom defaults', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      cli: AgentId('claude'),
      providerIdsByTool: {'claude': 'deepseek'},
      modelsByTool: {'claude': 'deepseek-v4-pro'},
      cliEffortLevels: {'claude': 'medium'},
    );

    final bundle = resolveTeamLaunchBundle(team: team, globalPresets: const []);

    expect(bundle.cli, const AgentId('claude'));
    expect(bundle.provider, 'deepseek');
    expect(bundle.model, 'deepseek-v4-pro');
    expect(bundle.effort, 'medium');
  });

  test('resolveTeamLaunchBundle reads active team preset', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      cli: AgentId('claude'),
      activePresetId: 'preset-cursor',
    );

    final bundle = resolveTeamLaunchBundle(
      team: team,
      globalPresets: const [cursorPreset],
    );

    expect(bundle.cli, const AgentId('cursor'));
    expect(bundle.provider, 'cursor-account');
    expect(bundle.model, 'composer-2.5');
    expect(bundle.sourcePreset, cursorPreset);
  });

  test(
    'resolveTeamLaunchBundle preset shape with missing preset returns unconfigured',
    () {
      const team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        activePresetId: 'missing-preset',
        providerIdsByTool: {'claude': 'deepseek'},
        modelsByTool: {'claude': 'deepseek-v4-pro'},
        cliEffortLevels: {'claude': 'medium'},
      );

      final bundle = resolveTeamLaunchBundle(
        team: team,
        globalPresets: const [],
      );

      expect(bundle.cli, const AgentId('claude'));
      expect(bundle.provider, isEmpty);
      expect(bundle.model, isEmpty);
      expect(bundle.effort, isEmpty);
      expect(bundle.sourcePreset, isNull);
      expect(bundle.isConfigured, isFalse);
    },
  );

  test('inherit member uses full team bundle including preset CLI', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      activePresetId: 'preset-cursor',
      members: [
        TeamMemberConfig(
          id: 'alice',
          name: 'Alice',
          activePresetId: TeamProfile.inheritPresetId,
        ),
      ],
    );

    final resolved = resolveMemberLaunch(
      team: team,
      member: team.members.single,
      globalPresets: const [cursorPreset],
    );

    expect(resolved.mode, MemberLaunchMode.inheritTeam);
    expect(resolved.cli, const AgentId('cursor'));
    expect(resolved.provider, 'cursor-account');
    expect(resolved.model, 'composer-2.5');
  });

  test('custom member does not inherit team provider or model', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      providerIdsByTool: {'claude': 'deepseek'},
      modelsByTool: {'claude': 'deepseek-v4-pro'},
      members: [
        TeamMemberConfig(
          id: 'alice',
          name: 'Alice',
          cli: AgentId('codex'),
          provider: 'codex-p',
          model: 'codex-m',
        ),
      ],
    );

    final resolved = resolveMemberLaunch(
      team: team,
      member: team.members.single,
      globalPresets: const [],
    );

    expect(resolved.mode, MemberLaunchMode.custom);
    expect(resolved.cli, const AgentId('codex'));
    expect(resolved.provider, 'codex-p');
    expect(resolved.model, 'codex-m');
  });

  test('memberForLaunch keeps member preset provider under team preset', () {
    const teamPreset = CliPreset(
      id: 'preset-team',
      name: 'Team Default',
      cli: AgentId('claude'),
      provider: 'team-provider',
      model: 'team-model',
      createdAt: 0,
      updatedAt: 0,
    );
    const memberPreset = CliPreset(
      id: 'preset-member',
      name: 'Member Override',
      cli: AgentId('claude'),
      provider: 'member-provider',
      model: 'member-model',
      createdAt: 0,
      updatedAt: 0,
    );
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      teamMode: TeamMode.native,
      cli: AgentId('claude'),
      activePresetId: 'preset-team',
      members: [
        TeamMemberConfig(
          id: 'inherit',
          name: 'inherit',
          activePresetId: TeamProfile.inheritPresetId,
        ),
        TeamMemberConfig(
          id: 'override',
          name: 'override',
          activePresetId: 'preset-member',
        ),
      ],
    );

    final inheritStaged = memberForLaunch(
      team: team,
      member: team.members.first,
      globalPresets: const [teamPreset, memberPreset],
    );
    final overrideStaged = memberForLaunch(
      team: team,
      member: team.members.last,
      globalPresets: const [teamPreset, memberPreset],
    );

    expect(inheritStaged.provider, 'team-provider');
    expect(inheritStaged.model, 'team-model');
    expect(overrideStaged.provider, 'member-provider');
    expect(overrideStaged.model, 'member-model');
  });

  test('member explicit preset overrides team bundle', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      activePresetId: 'preset-cursor',
      members: [
        TeamMemberConfig(
          id: 'alice',
          name: 'Alice',
          activePresetId: 'preset-claude',
        ),
      ],
    );

    final resolved = resolveMemberLaunch(
      team: team,
      member: team.members.single,
      globalPresets: const [claudePreset, cursorPreset],
    );

    expect(resolved.mode, MemberLaunchMode.memberPreset);
    expect(resolved.cli, const AgentId('claude'));
    expect(resolved.provider, 'deepseek');
    expect(resolved.model, 'deepseek-v4-pro');
  });

  test('memberForLaunch copies resolved CLI for mixed teams', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Team',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
      activePresetId: 'preset-cursor',
      members: [
        TeamMemberConfig(
          id: 'alice',
          name: 'Alice',
          activePresetId: TeamProfile.inheritPresetId,
        ),
      ],
    );

    final staged = memberForLaunch(
      team: team,
      member: team.members.single,
      globalPresets: const [cursorPreset],
    );

    expect(staged.cli, const AgentId('cursor'));
    expect(staged.provider, 'cursor-account');
    expect(staged.model, 'composer-2.5');
  });

  test('presetsForCli filters by catalog CLI', () {
    final items = presetsForCli(const [
      claudePreset,
      cursorPreset,
    ], const AgentId('codex'));
    expect(items, isEmpty);

    final claudeItems = presetsForCli(const [
      claudePreset,
      cursorPreset,
    ], const AgentId('claude'));
    expect(claudeItems, const [claudePreset]);
  });

  test(
    'presetsByRecentUse sorts by lastUsedAt descending, stable for ties',
    () {
      const a = CliPreset(
        id: 'a',
        name: 'A',
        cli: AgentId('claude'),
        provider: 'p',
        model: 'm',
        createdAt: 0,
        updatedAt: 0,
        lastUsedAt: 10,
      );
      const b = CliPreset(
        id: 'b',
        name: 'B',
        cli: AgentId('claude'),
        provider: 'p',
        model: 'm',
        createdAt: 0,
        updatedAt: 0,
        lastUsedAt: 0,
      );
      const c = CliPreset(
        id: 'c',
        name: 'C',
        cli: AgentId('claude'),
        provider: 'p',
        model: 'm',
        createdAt: 0,
        updatedAt: 0,
        lastUsedAt: 20,
      );
      const d = CliPreset(
        id: 'd',
        name: 'D',
        cli: AgentId('claude'),
        provider: 'p',
        model: 'm',
        createdAt: 0,
        updatedAt: 0,
        lastUsedAt: 0,
      );

      final sorted = presetsByRecentUse(const [a, b, c, d]);
      expect(sorted.map((p) => p.id).toList(), ['c', 'a', 'b', 'd']);
    },
  );

  test('teamPresetPickerItems returns all presets for mixed teams', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Mixed',
      teamMode: TeamMode.mixed,
      cli: AgentId('claude'),
    );

    final items = teamPresetPickerItems(
      team: team,
      allPresets: const [cursorPreset, claudePreset],
    );

    expect(items, const [claudePreset, cursorPreset]);
  });

  test('teamPresetPickerItems filters by team cli for native teams', () {
    const team = TeamProfile(
      id: 'team',
      name: 'Native',
      cli: AgentId('claude'),
    );

    final items = teamPresetPickerItems(
      team: team,
      allPresets: const [cursorPreset, claudePreset],
    );

    expect(items, const [claudePreset]);
  });

  test('cliForPresetId resolves CLI from global preset id', () {
    expect(
      cliForPresetId('preset-cursor', const [claudePreset, cursorPreset]),
      const AgentId('cursor'),
    );
    expect(
      cliForPresetId('preset-claude', const [claudePreset, cursorPreset]),
      const AgentId('claude'),
    );
    expect(cliForPresetId('missing', const [claudePreset]), isNull);
    expect(cliForPresetId('', const [claudePreset]), isNull);
  });
}
