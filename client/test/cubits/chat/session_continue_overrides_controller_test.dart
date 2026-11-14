import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_continue_overrides_controller.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/cli_preset.dart';
import 'package:teampilot/models/session_continue_overrides.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/models/workspace_folder.dart';

void main() {
  const controller = SessionContinueOverridesController();

  AppSession simpleSession() {
    return AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [WorkspaceFolder(path: '/w')],
      cli: AgentId('claude'),
      provider: 'anthropic',
      model: 'claude-sonnet',
      effort: 'high',
      presetId: 'preset-a',
      createdAt: 1,
      updatedAt: 1,
    );
  }

  CliPreset claudePreset({String id = 'preset-b'}) {
    return CliPreset(
      id: id,
      name: 'Beta',
      cli: AgentId('claude'),
      provider: 'openai',
      model: 'gpt-4o',
      effort: 'medium',
      createdAt: 0,
      updatedAt: 0,
    );
  }

  group('patchPreset', () {
    test('same-CLI preset updates Simple identity fields', () {
      final patched = controller.patchPreset(
        session: simpleSession(),
        preset: claudePreset(),
        lockedCli: CliTool.claude,
      );

      expect(patched, isNotNull);
      expect(patched!.presetId, 'preset-b');
      expect(patched.provider, 'openai');
      expect(patched.model, 'gpt-4o');
      expect(patched.effort, 'medium');
    });

    test('cross-CLI preset is rejected', () {
      final patched = controller.patchPreset(
        session: simpleSession(),
        preset: claudePreset().copyWith(cli: AgentId('codex')),
        lockedCli: CliTool.claude,
      );

      expect(patched, isNull);
    });

    test(
      'team member preset expands override without touching other members',
      () {
        final session = simpleSession().copyWith(
          sessionTeam: 'team-1',
          continueOverrides: const SessionContinueOverrides(
            memberOverrides: {
              'reviewer-0': SessionMemberContinueOverride(
                presetId: 'keep-me',
                provider: 'anthropic',
                model: 'claude-opus',
              ),
            },
          ),
        );

        final patched = controller.patchPreset(
          session: session,
          preset: claudePreset(),
          memberId: 'builder-0',
          lockedCli: CliTool.claude,
        );

        expect(patched, isNotNull);
        final builder = patched!.continueOverrides.memberOverrides['builder-0'];
        expect(builder?.presetId, 'preset-b');
        expect(builder?.provider, 'openai');
        expect(builder?.model, 'gpt-4o');
        expect(builder?.effort, 'medium');
        expect(
          patched.continueOverrides.memberOverrides['reviewer-0']?.presetId,
          'keep-me',
        );
      },
    );
  });

  group('patchCustom', () {
    test('clears presetId and updates provider/model/effort for Simple', () {
      final patched = controller.patchCustom(
        session: simpleSession(),
        provider: 'openai',
        model: 'gpt-4o',
        effort: 'low',
      );

      expect(patched, isNotNull);
      expect(patched!.presetId, '');
      expect(patched.provider, 'openai');
      expect(patched.model, 'gpt-4o');
      expect(patched.effort, 'low');
      expect(patched.cli, const AgentId('claude'));
    });

    test('returns null for team sessions', () {
      final session = simpleSession().copyWith(sessionTeam: 'team-1');

      final patched = controller.patchCustom(
        session: session,
        provider: 'openai',
        model: 'gpt-4o',
        effort: 'low',
      );

      expect(patched, isNull);
    });
  });
}
