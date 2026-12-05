import 'package:teampilot_common/agent_id.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/session_list_entry.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

void main() {
  test('fromSession keeps list fields and folder metadata', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      display: 'Hello',
      sessionTeam: 't1',
      folders: [WorkspaceFolder(path: '/repo')],
      createdAt: 10,
      updatedAt: 20,
      archived: true,
      pinned: true,
      sortOrder: 3,
      purpose: SessionPurpose.teamGeneration,
      workflowId: 'wf',
    );
    final entry = SessionListEntry.fromSession(session);
    expect(entry.sessionId, 's1');
    expect(entry.display, 'Hello');
    expect(entry.sessionTeam, 't1');
    expect(entry.archived, isTrue);
    expect(entry.pinned, isTrue);
    expect(entry.sortOrder, 3);
    expect(entry.purpose, SessionPurpose.teamGeneration);
    expect(entry.workflowId, 'wf');
    final list = entry.toListSession('w1');
    expect(list.display, 'Hello');
    expect(list.folders.single.path, '/repo');
    expect(list.members, isEmpty);
    expect(list.archived, isTrue);
  });

  test('round-trips json including unknown-purpose fail-closed to normal', () {
    final entry = SessionListEntry.fromJson({
      'sessionId': 's',
      'display': 'd',
      'purpose': 'not-a-purpose',
      'createdAt': 1,
    });
    expect(entry.purpose, SessionPurpose.normal);
    expect(SessionListEntry.fromJson(entry.toJson()).sessionId, 's');
  });

  test(
    'carries the persisted ACP flag and CLI so a stub is not judged PTY',
    () {
      final acp = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        display: 'ACP',
        cli: AgentId('claude'),
        protocol: AgentProtocol.acp,
        createdAt: 10,
      );
      final acpEntry = SessionListEntry.fromSession(acp);
      expect(acpEntry.isAcp, isTrue);
      expect(acpEntry.cli, const AgentId('claude'));

      final acpStub = acpEntry.toListSession('w1');
      expect(acpStub.isAcp, isTrue);
      expect(acpStub.cli, const AgentId('claude'));
      expect(isAcpChatSession(acpStub), isTrue);

      final roundTripped = SessionListEntry.fromJson(acpEntry.toJson());
      expect(roundTripped.isAcp, isTrue);
      expect(roundTripped.cli, const AgentId('claude'));
      expect(isAcpChatSession(roundTripped.toListSession('w1')), isTrue);

      final pty = AppSession(
        sessionId: 's2',
        workspaceId: 'w1',
        display: 'PTY',
        cli: AgentId('claude'),
        createdAt: 11,
      );
      final ptyEntry = SessionListEntry.fromSession(pty);
      expect(ptyEntry.isAcp, isFalse);
      expect(ptyEntry.toJson()['protocol'], 'tui');

      final legacy = SessionListEntry.fromJson({
        'sessionId': 's3',
        'display': 'legacy',
        'createdAt': 1,
      });
      expect(legacy.isAcp, isFalse);
      expect(legacy.cli, isNull);
    },
  );

  test('legacy boolean acp key resolves for index rows', () {
    final legacyAcp = SessionListEntry.fromJson({
      'sessionId': 's1',
      'cli': 'gemini',
      'acp': true,
      'createdAt': 1,
    });
    expect(legacyAcp.isAcp, isTrue);
    expect(legacyAcp.toListSession('w1').isAcp, isTrue);

    final legacyPty = SessionListEntry.fromJson({
      'sessionId': 's2',
      'cli': 'gemini',
      'acp': false,
      'createdAt': 1,
    });
    expect(legacyPty.isAcp, isFalse);
  });
}
