import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/chat/launch/session/team_config_launch_validator.dart';

import '../../support/in_memory_filesystem.dart';

void main() {
  // Stub: provider ids starting with "official" are treated as official
  // providers (which ship their own model, so no model selection is required).
  final validator = TeamConfigLaunchValidator(
    storage: fakeHomeStorage(),
    isOfficialProvider: (cli, providerId) async =>
        providerId.startsWith('official'),
  );

  TeamMemberConfig member(
    String name, {
    String provider = '',
    String model = '',
    AgentId? cli,
    String? activePresetId,
  }) => TeamMemberConfig(
    id: name,
    name: name,
    provider: provider,
    model: model,
    cli: cli,
    activePresetId: activePresetId,
  );

  TeamMemberConfig inheritMember(String name) =>
      member(name, activePresetId: TeamProfile.inheritPresetId);

  group('native mode', () {
    test(
      'passes when team has an explicit default provider and model',
      () async {
        final team = TeamProfile(
          id: 'team',
          name: 'Team',
          cli: AgentId('claude'),
          teamMode: TeamMode.native,
          providerIdsByTool: const {'claude': 'prov-1'},
          modelsByTool: const {'claude': 'sonnet'},
          members: [inheritMember('alice')],
        );

        final result = await validator.validate(team);

        expect(result.hasIssues, isFalse);
      },
    );

    test('passes when every member supplies provider + model', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        members: [
          member('alice', provider: 'prov-1', model: 'sonnet'),
          member('bob', provider: 'prov-2', model: 'opus'),
        ],
      );

      final result = await validator.validate(team);

      expect(result.hasIssues, isFalse);
    });

    test('flags team default + provider when nothing is configured', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        members: [member('alice')],
      );

      final result = await validator.validate(team);

      expect(
        result.issues.map((i) => i.kind),
        containsAll([
          TeamConfigIssueKind.teamDefaultProviderMissing,
          TeamConfigIssueKind.memberProviderMissing,
        ]),
      );
      // No provider → model is not flagged (its requirement depends on which
      // provider is chosen).
      expect(
        result.issues.map((i) => i.kind),
        isNot(contains(TeamConfigIssueKind.memberModelMissing)),
      );
      expect(result.firstMemberId, 'alice');
    });

    test('uses strict default: global sole provider is not counted', () async {
      // Only providerIdsByTool[cli] counts; an empty map is "no default".
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        members: [member('alice', model: 'sonnet')],
      );

      final result = await validator.validate(team);

      expect(
        result.issues.map((i) => i.kind),
        contains(TeamConfigIssueKind.memberProviderMissing),
      );
    });

    test(
      'passes when team custom defaults satisfy inheriting members',
      () async {
        final team = TeamProfile(
          id: 'team',
          name: 'Team',
          cli: AgentId('claude'),
          teamMode: TeamMode.native,
          providerIdsByTool: const {'claude': 'prov-1'},
          modelsByTool: const {'claude': 'sonnet'},
          members: [inheritMember('alice')],
        );

        final result = await validator.validate(team);

        expect(result.hasIssues, isFalse);
      },
    );

    test(
      'flags stale team preset id as missing team default and member provider',
      () async {
        final team = TeamProfile(
          id: 'team',
          name: 'Team',
          cli: AgentId('claude'),
          teamMode: TeamMode.native,
          activePresetId: 'missing-preset',
          members: [inheritMember('alice')],
        );

        final result = await validator.validate(team);

        expect(
          result.issues.map((i) => i.kind),
          containsAll([
            TeamConfigIssueKind.teamDefaultProviderMissing,
            TeamConfigIssueKind.memberProviderMissing,
          ]),
        );
      },
    );

    test('passes when members inherit team preset via globalPresets', () async {
      const preset = CliPreset(
        id: 'preset-team',
        name: 'Team Default',
        cli: AgentId('claude'),
        provider: 'prov-1',
        model: 'sonnet',
        createdAt: 0,
        updatedAt: 0,
      );
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        activePresetId: 'preset-team',
        members: const [
          TeamMemberConfig(
            id: 'alice',
            name: 'alice',
            activePresetId: TeamProfile.inheritPresetId,
          ),
          TeamMemberConfig(
            id: 'bob',
            name: 'bob',
            activePresetId: TeamProfile.inheritPresetId,
          ),
        ],
      );

      final result = await validator.validate(
        team,
        globalPresets: const [preset],
      );

      expect(result.hasIssues, isFalse);
    });

    test('flags missing model for a non-official member provider', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        members: [member('alice', provider: 'prov-1')],
      );

      final result = await validator.validate(team);

      // alice provides a (non-official) provider → only her missing model.
      expect(
        result.issues.map((i) => i.kind),
        equals([TeamConfigIssueKind.memberModelMissing]),
      );
    });

    test('official member provider does not require a model', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.native,
        members: [member('alice', provider: 'official-anthropic')],
      );

      final result = await validator.validate(team);

      expect(result.hasIssues, isFalse);
    });
  });

  group('mixed mode', () {
    test(
      'flags missing provider when custom member has no own config',
      () async {
        final team = TeamProfile(
          id: 'team',
          name: 'Team',
          cli: AgentId('flashskyai'),
          teamMode: TeamMode.mixed,
          members: [member('alice')],
        );

        final result = await validator.validate(team);

        expect(
          result.issues.map((i) => i.kind),
          contains(TeamConfigIssueKind.memberCliMissing),
        );
        expect(
          result.issues.map((i) => i.kind),
          isNot(contains(TeamConfigIssueKind.memberModelMissing)),
        );
      },
    );

    test('passes when member inherits team custom defaults', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('claude'),
        teamMode: TeamMode.mixed,
        providerIdsByTool: const {'claude': 'prov-1'},
        modelsByTool: const {'claude': 'sonnet'},
        members: [inheritMember('alice')],
      );

      final result = await validator.validate(team);

      expect(result.hasIssues, isFalse);
    });

    test('flags missing model for a non-official member provider', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('flashskyai'),
        teamMode: TeamMode.mixed,
        members: [member('alice', cli: AgentId('claude'), provider: 'prov-x')],
      );

      final result = await validator.validate(team);

      expect(
        result.issues.map((i) => i.kind),
        equals([TeamConfigIssueKind.memberModelMissing]),
      );
    });

    test('official member provider does not require a model', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('flashskyai'),
        teamMode: TeamMode.mixed,
        members: [
          member(
            'alice',
            cli: AgentId('claude'),
            provider: 'official-anthropic',
          ),
        ],
      );

      final result = await validator.validate(team);

      expect(result.hasIssues, isFalse);
    });

    test('passes when each member has cli + provider + model', () async {
      final team = TeamProfile(
        id: 'team',
        name: 'Team',
        cli: AgentId('flashskyai'),
        teamMode: TeamMode.mixed,
        members: [
          member('alice', cli: AgentId('claude'), provider: 'p', model: 'm'),
        ],
      );

      final result = await validator.validate(team);

      expect(result.hasIssues, isFalse);
    });
  });

  test('ignores invalid (unnamed) members', () async {
    final team = TeamProfile(
      id: 'team',
      name: 'Team',
      cli: AgentId('claude'),
      teamMode: TeamMode.native,
      providerIdsByTool: const {'claude': 'prov-1'},
      modelsByTool: const {'claude': 'sonnet'},
      members: [const TeamMemberConfig(id: '', name: '  ')],
    );

    final result = await validator.validate(team);

    expect(result.hasIssues, isFalse);
  });
}
