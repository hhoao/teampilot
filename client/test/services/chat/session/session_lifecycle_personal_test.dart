import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/services/chat/session/session_lifecycle_service.dart';
import '../../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/cli/registry/agent_ports/agent_catalog.dart';

class _Svc extends SessionLifecycleService {
  _Svc()
    : super(
        cliToolRegistry: AgentCatalog.instance,
        appDataBasePath: Directory.systemTemp.path,
        storage: fakeHomeStorage(),
      );
  bool personalFor(Workspace p, AppSession s) => debugIsPersonalLaunch(p, s);
}

void main() {
  final workspace = Workspace(
    workspaceId: 'p1',
    folders: const [WorkspaceFolder(path: '/tmp/repo')],
    createdAt: 0,
  );

  test('empty sessionTeam => personal launch', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'p1',
      folders: const [WorkspaceFolder(path: '/tmp/repo')],
      sessionTeam: '',
      createdAt: 0,
    );
    expect(_Svc().personalFor(workspace, session), isTrue);
  });

  test('non-empty sessionTeam => team launch', () {
    final session = AppSession(
      sessionId: 's1',
      workspaceId: 'p1',
      folders: const [WorkspaceFolder(path: '/tmp/repo')],
      sessionTeam: 'team-x',
      createdAt: 0,
    );
    expect(_Svc().personalFor(workspace, session), isFalse);
  });
}
