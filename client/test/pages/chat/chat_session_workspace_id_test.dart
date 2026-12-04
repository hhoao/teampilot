import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/pages/chat/session_chat_view.dart';

void main() {
  final workspace = Workspace(workspaceId: 'ws-real', createdAt: 1);

  test('the session workspace wins when present', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'ws-session',
      createdAt: 1,
    );

    expect(chatSessionWorkspaceId(session, workspace), 'ws-session');
  });

  test('a session stub without a workspace falls back to the view workspace', () {
    final session = AppSession(sessionId: 's1', workspaceId: '', createdAt: 1);

    expect(chatSessionWorkspaceId(session, workspace), 'ws-real');
  });
}
