import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_member_binding.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  AppSession session({AgentIdentityRef? cli, String team = '', bool? acp}) =>
      AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        createdAt: 1,
        cli: cli?.agentId,
        sessionTeam: team,
        protocol: acp == null
            ? null
            : (acp ? AgentProtocol.acp : AgentProtocol.tui),
      );

  test('gemini simple is ACP', () {
    expect(isAcpChatSession(session(cli: const AgentId('gemini'))), isTrue);
  });

  test('claude simple default is not ACP', () {
    expect(isAcpChatSession(session(cli: const AgentId('claude'))), isFalse);
  });

  test('claude simple with acp is ACP', () {
    expect(
      isAcpChatSession(session(cli: const AgentId('claude'), acp: true)),
      isTrue,
    );
  });

  test('teamed claude with acp true is not ACP', () {
    expect(
      isAcpChatSession(
        session(cli: const AgentId('claude'), team: 't1', acp: true),
      ),
      isFalse,
    );
  });

  test('isAcpChatSeat is binding-only and never true for simple sessions', () {
    final mixed = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      createdAt: 1,
      sessionTeam: 't1',
      members: const [
        SessionMemberBinding(
          rosterMemberId: 'lead',
          taskId: 't',
          protocol: AgentProtocol.acp,
        ),
      ],
    );
    expect(isAcpChatSeat(mixed, 'lead'), isTrue);
    expect(isAcpChatSeat(mixed, 'missing'), isFalse);
    expect(isAcpChatSession(mixed), isFalse);

    final simple = session(cli: const AgentId('claude'), acp: true);
    expect(isAcpChatSeat(simple, simple.sessionId), isFalse);
    expect(isAcpChatSession(simple), isTrue);
  });
}
