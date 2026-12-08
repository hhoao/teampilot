import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/acp_session_selection.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  test('claude simple defaults acp false and persists it explicitly', () {
    final s = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
    );
    expect(s.isAcp, isFalse);
    // Explicit false, so a later default/inference change cannot flip a
    // persisted PTY session to ACP.
    expect(s.toJson()['protocol'], 'tui');
    expect(AppSession.fromJson(s.toJson()).isAcp, isFalse);
  });

  test('acp mode survives a JSON round-trip only on acp sessions', () {
    final acp = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
      acpMode: 'plan',
    );
    expect(acp.toJson()['acpMode'], 'plan');
    expect(AppSession.fromJson(acp.toJson()).acpMode, 'plan');
    expect(acp.simpleIdentity.acpMode, 'plan');

    final configured = acp.copyWith(acpConfig: const {'sandbox': 'true'});
    expect(configured.toJson()['acpConfig'], {'sandbox': 'true'});
    expect(AppSession.fromJson(configured.toJson()).acpConfig, {
      'sandbox': 'true',
    });
    expect(configured.simpleIdentity.acpConfig, {'sandbox': 'true'});

    final pty = AppSession(
      sessionId: 's2',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
      protocol: AgentProtocol.tui,
      acpMode: 'plan',
    );
    expect(pty.acpMode, isEmpty);
    expect(pty.toJson().containsKey('acpMode'), isFalse);
  });

  test('gemini simple defaults to tui without an explicit protocol', () {
    final s = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('gemini'),
    );
    expect(s.isAcp, isFalse);
    expect(s.toJson()['protocol'], 'tui');
  });

  test('qoder simple defaults to tui without an explicit protocol', () {
    final s = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('qoder'),
    );
    expect(
      s.isAcp,
      isFalse,
      reason: 'Protocol inference belongs to launch planning',
    );
    expect(s.toJson()['protocol'], 'tui');
    expect(AppSession.fromJson(s.toJson()).isAcp, isFalse);
  });

  test('JSON without protocol defaults to tui', () {
    expect(
      AppSession.fromJson({
        'sessionId': 's1',
        'workspaceId': 'w1',
        'createdAt': 1,
        'cli': 'gemini',
      }).isAcp,
      isFalse,
    );
    expect(
      AppSession.fromJson({
        'sessionId': 's1',
        'workspaceId': 'w1',
        'createdAt': 1,
        'cli': 'claude',
      }).isAcp,
      isFalse,
    );
  });

  test('legacy boolean acp key resolves; explicit protocol wins', () {
    AppSession legacy(Map<String, Object?> extra) => AppSession.fromJson({
      'sessionId': 's1',
      'workspaceId': 'w1',
      'createdAt': 1,
      ...extra,
    });
    // Documents written before the `protocol` key stored `"acp": true`.
    expect(legacy({'cli': 'gemini', 'acp': true}).isAcp, isTrue);
    expect(legacy({'cli': 'claude', 'acp': true}).isAcp, isTrue);
    expect(legacy({'cli': 'gemini', 'acp': false}).isAcp, isFalse);
    // An explicit protocol key always wins over the legacy flag.
    expect(
      legacy({'cli': 'claude', 'protocol': 'tui', 'acp': true}).isAcp,
      isFalse,
    );
    expect(
      legacy({'cli': 'gemini', 'protocol': 'acp', 'acp': false}).isAcp,
      isTrue,
    );
  });

  test('acp true round-trips; explicit false wins over gemini inference', () {
    final on = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
    );
    expect(AppSession.fromJson(on.toJson()).isAcp, isTrue);

    final geminiOff = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('gemini'),
      protocol: AgentProtocol.tui,
    );
    expect(geminiOff.isAcp, isFalse);
    expect(geminiOff.toJson()['protocol'], 'tui');
    expect(AppSession.fromJson(geminiOff.toJson()).isAcp, isFalse);
  });

  test('acpPermission omits fullAccess and round-trips ask only when acp', () {
    final off = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
    );
    expect(off.acpPermission, LaunchSecurityPolicy.fullAccess);
    expect(off.toJson().containsKey('acpPermission'), isFalse);

    final ask = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('claude'),
      protocol: AgentProtocol.acp,
      acpPermission: LaunchSecurityPolicy.ask,
    );
    expect(ask.toJson()['acpPermission'], 'ask');
    expect(
      AppSession.fromJson(ask.toJson()).acpPermission,
      LaunchSecurityPolicy.ask,
    );

    final team = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      sessionTeam: 'team-1',
      acpPermission: LaunchSecurityPolicy.ask,
    );
    expect(team.isAcp, isFalse);
    expect(team.acpPermission, LaunchSecurityPolicy.fullAccess);
    expect(team.toJson().containsKey('acpPermission'), isFalse);
  });

  test('withAcpSelection rewrites the personal seat', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      cli: AgentId('codebuddy'),
      protocol: AgentProtocol.acp,
    );
    final updated = session.withAcpSelection(
      const AcpSessionSelection(
        mode: 'bypassPermissions',
        config: {'thought_level': 'high'},
      ),
    );
    expect(updated.acpMode, 'bypassPermissions');
    expect(updated.acpConfig, {'thought_level': 'high'});
    expect(
      identical(
        updated.withAcpSelection(
          const AcpSessionSelection(
            mode: 'bypassPermissions',
            config: {'thought_level': 'high'},
          ),
        ),
        updated,
      ),
      isTrue,
      reason: 'an unchanged selection must not rewrite the row',
    );
  });

  test('withAcpSelection targets one member binding and round-trips', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      sessionTeam: 'team-1',
      members: const [
        SessionMemberBinding(
          rosterMemberId: 'lead',
          taskId: 't1',
          protocol: AgentProtocol.acp,
          cli: AgentId('codebuddy'),
        ),
        SessionMemberBinding(
          rosterMemberId: 'pty',
          taskId: 't2',
          protocol: AgentProtocol.tui,
        ),
      ],
    );
    final updated = session.withAcpSelection(
      const AcpSessionSelection(
        mode: 'bypassPermissions',
        config: {'thought_level': 'high'},
      ),
      memberId: 'lead',
    );
    final lead = updated.members.first;
    expect(lead.acpMode, 'bypassPermissions');
    expect(lead.acpConfig, {'thought_level': 'high'});
    expect(updated.members.last.acpMode, isEmpty);
    expect(updated.acpMode, isEmpty, reason: 'team rows have no personal seat');

    final disk = AppSession.fromJson(updated.toJson());
    expect(disk.members.first.acpMode, 'bypassPermissions');
    expect(disk.members.first.acpConfig, {'thought_level': 'high'});

    // A TUI member never stores ACP state, even if handed one.
    final ptyPatched = updated.withAcpSelection(
      const AcpSessionSelection(mode: 'plan'),
      memberId: 'pty',
    );
    expect(ptyPatched.members.last.acpMode, isEmpty);
  });
}
