import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/capabilities/provider_capability.dart';
import 'package:teampilot/services/cli/claude/capabilities/provider.dart';
import 'package:teampilot/services/cli/codex/capabilities/provider.dart';

void main() {
  test('resolveLaunchEffort prefers member over team', () {
    const capability = ClaudeProviderCapability();
    final team = TeamProfile(
      id: 't1',
      name: 'Team',
      cli: AgentId('claude'),
      members: const [],
      cliEffortLevels: const {'claude': 'low'},
    );
    final member = TeamMemberConfig(id: 'm1', name: 'M', effort: 'max');
    expect(
      resolveLaunchEffort(
        capability: capability,
        cli: const AgentId('claude'),
        context: EffortResolveContext(
          team: team,
          member: member,
          model: 'sonnet',
        ),
      ),
      'max',
    );
  });

  test('resolveLaunchEffort falls back to team then default', () {
    final capability = CodexProviderCapability();
    final team = TeamProfile(
      id: 't1',
      name: 'Team',
      cli: AgentId('codex'),
      members: const [],
      cliEffortLevels: const {'codex': 'minimal'},
    );
    expect(
      resolveLaunchEffort(
        capability: capability,
        cli: const AgentId('codex'),
        context: EffortResolveContext(team: team, model: 'gpt-5.4'),
      ),
      'minimal',
    );
    expect(
      resolveLaunchEffort(
        capability: capability,
        cli: const AgentId('codex'),
        context: const EffortResolveContext(model: 'gpt-5.4'),
      ),
      'high',
    );
  });

  // Guards the removal of the legacy `claudeEffortLevel` model field: claude is
  // now map-only like every other CLI, and its 'high' default comes solely from
  // ClaudeEffortCapability — never the model.
  test(
    'claude effort is map-only; unset team is "" but launch defaults high',
    () {
      const capability = ClaudeProviderCapability();
      final team = TeamProfile(
        id: 't1',
        name: 'Team',
        cli: AgentId('claude'),
        members: const [],
      );
      // No model-level claude default: unset reads empty, like codex/cursor/etc.
      expect(team.effortForCli(AgentId('claude')), '');
      // …yet the launch resolver still supplies claude's 'high'.
      expect(
        resolveLaunchEffort(
          capability: capability,
          cli: const AgentId('claude'),
          context: const EffortResolveContext(model: 'sonnet'),
        ),
        'high',
      );
      // Clearing an entry removes it (no implicit 'high' write-back).
      final set = team.withEffortForCli(AgentId('claude'), 'low');
      expect(set.effortForCli(AgentId('claude')), 'low');
      expect(
        set
            .withEffortForCli(AgentId('claude'), '')
            .effortForCli(AgentId('claude')),
        '',
      );
    },
  );
}
