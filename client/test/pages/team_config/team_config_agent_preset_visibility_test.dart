import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/pages/team_config/team_config_helpers.dart';

void main() {
  bool supports(AgentIdentityRef cli) =>
      cli.value == const AgentId('claude').value ||
      cli.value == const AgentId('flashskyai').value;

  test('mixed mode hides agent preset until member CLI is chosen', () {
    const mixedTeam = TeamProfile(
      id: 't',
      name: 'T',
      cli: AgentId('claude'),
      teamMode: TeamMode.mixed,
    );
    const inherit = TeamMemberConfig(id: 'm', name: 'dev');
    const withClaude = TeamMemberConfig(
      id: 'm',
      name: 'dev',
      cli: AgentId('claude'),
    );
    const withCodex = TeamMemberConfig(
      id: 'm',
      name: 'dev',
      cli: AgentId('codex'),
    );

    expect(
      computeMemberShowsAgentPreset(
        team: mixedTeam,
        member: inherit,
        supportsPreset: supports,
      ),
      isFalse,
    );
    expect(
      computeMemberShowsAgentPreset(
        team: mixedTeam,
        member: withClaude,
        supportsPreset: supports,
      ),
      isTrue,
    );
    expect(
      computeMemberShowsAgentPreset(
        team: mixedTeam,
        member: withCodex,
        supportsPreset: supports,
      ),
      isFalse,
    );
  });

  test('native mode follows team CLI for agent preset visibility', () {
    const nativeClaude = TeamProfile(
      id: 't',
      name: 'T',
      cli: AgentId('claude'),
    );
    const nativeCodex = TeamProfile(id: 't', name: 'T', cli: AgentId('codex'));
    const member = TeamMemberConfig(id: 'm', name: 'dev');

    expect(
      computeMemberShowsAgentPreset(
        team: nativeClaude,
        member: member,
        supportsPreset: supports,
      ),
      isTrue,
    );
    expect(
      computeMemberShowsAgentPreset(
        team: nativeCodex,
        member: member,
        supportsPreset: supports,
      ),
      isFalse,
    );
  });
}
