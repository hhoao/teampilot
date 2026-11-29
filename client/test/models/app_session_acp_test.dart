import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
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
}
