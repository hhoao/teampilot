import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/session_open_request.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/chat/launch/connect/session_connect_job.dart';

void main() {
  final workspace = Workspace(
    workspaceId: 'workspace-1',
    folders: const [WorkspaceFolder(path: '/workspace')],
    createdAt: 1,
  );
  const team = TeamProfile(
    id: 'team-1',
    name: 'Team',
    members: [TeamMemberConfig(id: 'member-1', name: 'Member')],
  );
  const member = TeamMemberConfig(id: 'member-1', name: 'Member');
  final session = AppSession(
    sessionId: 'session-1',
    workspaceId: workspace.workspaceId,
    folders: workspace.folders,
    sessionTeam: team.id,
    createdAt: 1,
  );
  final request = SessionOpenRequest(
    session: session,
    workspace: workspace,
    team: team,
    member: member,
  );

  SessionConnectJob personalJob() => SessionConnectJob(
    session: AppSession(
      sessionId: 'personal-session',
      workspaceId: workspace.workspaceId,
      folders: workspace.folders,
      createdAt: 1,
    ),
    request: SessionOpenRequest(session: session),
    generation: 1,
    workspace: workspace,
    reason: LaunchReason.create,
  );

  test('job identity uses session and selected member', () {
    final job = SessionConnectJob(
      session: session,
      request: request,
      generation: 3,
      workspace: workspace,
      team: team,
      member: member,
      reason: LaunchReason.openExisting,
    );

    expect(job.sessionId, session.sessionId);
    expect(job.memberId, member.id);
    expect(job.generation, 3);
    expect(job.reason, LaunchReason.openExisting);
  });

  test('personal job uses session id as member identity', () {
    final job = personalJob();
    expect(job.memberId, job.session.sessionId);
  });
}
