import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  test('typeId round-trips; defaults to the instance id when absent', () {
    const b = SessionMemberBinding(
      rosterMemberId: 'builder-0',
      typeId: 'builder',
      taskId: 't1',
    );
    final back = SessionMemberBinding.fromJson(b.toJson());
    expect(back.rosterMemberId, 'builder-0');
    expect(back.typeId, 'builder');
    expect(back.taskId, 't1');

    // legacy json without typeId falls back to the instance id
    final legacy = SessionMemberBinding.fromJson({
      'rosterMemberId': 'reviewer',
      'taskId': 't2',
    });
    expect(legacy.typeId, 'reviewer');
  });

  test('cli round-trips; absent key is null', () {
    const withCli = SessionMemberBinding(
      rosterMemberId: 'team-lead',
      taskId: 't1',
      cli: AgentId('claude'),
    );
    final back = SessionMemberBinding.fromJson(withCli.toJson());
    expect(back.cli, const AgentId('claude'));
    expect(withCli.toJson()['cli'], 'claude');

    final legacy = SessionMemberBinding.fromJson({
      'rosterMemberId': 'team-lead',
      'taskId': 't2',
    });
    expect(legacy.cli, isNull);

    final kept = withCli.withNativeSessionId('cursor', 'native-1');
    expect(kept.cli, const AgentId('claude'));
    expect(kept.nativeSessionIds['cursor'], 'native-1');
  });

  test('protocol defaults to tui, persists explicitly, round-trips acp', () {
    const off = SessionMemberBinding(rosterMemberId: 'lead', taskId: 't1');
    expect(off.isAcp, isFalse);
    // Explicit false: a seat's mode must not depend on a missing key.
    expect(off.toJson()['protocol'], 'tui');
    expect(SessionMemberBinding.fromJson(off.toJson()).isAcp, isFalse);
    expect(
      SessionMemberBinding.fromJson({
        'rosterMemberId': 'lead',
        'taskId': 't1',
      }).isAcp,
      isFalse,
    );

    const on = SessionMemberBinding(
      rosterMemberId: 'lead',
      taskId: 't1',
      protocol: AgentProtocol.acp,
    );
    expect(on.toJson()['protocol'], 'acp');
    expect(SessionMemberBinding.fromJson(on.toJson()).isAcp, isTrue);

    final kept = on.withNativeSessionId('cursor', 'n1');
    expect(kept.isAcp, isTrue);
    expect(on, isNot(off));
    expect(on.hashCode, isNot(off.hashCode));
  });

  test('legacy boolean acp key resolves; explicit protocol wins', () {
    SessionMemberBinding legacy(Map<String, Object?> extra) =>
        SessionMemberBinding.fromJson({
          'rosterMemberId': 'lead',
          'taskId': 't1',
          ...extra,
        });
    expect(legacy({'acp': true}).isAcp, isTrue);
    expect(legacy({'acp': false}).isAcp, isFalse);
    expect(legacy({'protocol': 'tui', 'acp': true}).isAcp, isFalse);
    expect(legacy({'protocol': 'acp', 'acp': false}).isAcp, isTrue);
  });

  test('acpPermission omits unless acp ask', () {
    const pty = SessionMemberBinding(rosterMemberId: 'lead', taskId: 't1');
    expect(pty.acpPermission, LaunchSecurityPolicy.fullAccess);
    expect(pty.toJson().containsKey('acpPermission'), isFalse);

    const acpFull = SessionMemberBinding(
      rosterMemberId: 'lead',
      taskId: 't1',
      protocol: AgentProtocol.acp,
    );
    expect(acpFull.toJson().containsKey('acpPermission'), isFalse);

    const ask = SessionMemberBinding(
      rosterMemberId: 'lead',
      taskId: 't1',
      protocol: AgentProtocol.acp,
      acpPermission: LaunchSecurityPolicy.ask,
    );
    expect(ask.toJson()['acpPermission'], 'ask');
    expect(
      SessionMemberBinding.fromJson(ask.toJson()).acpPermission,
      LaunchSecurityPolicy.ask,
    );
    expect(
      ask.withNativeSessionId('cursor', 'n1').acpPermission,
      LaunchSecurityPolicy.ask,
    );
  });
}
