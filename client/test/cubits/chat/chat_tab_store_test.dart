import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/models/workspace.dart';
import 'package:teampilot/models/workspace_folder.dart';

import '../../support/in_memory_filesystem.dart';

ChatTab _tab(String id) => ChatTab(
  info: ChatTabInfo(id: id, title: id, subtitle: ''),
  cliTeamName: id,
);

void main() {
  test('effectiveCliTeamName prefers persisted session over provisional', () {
    final tab =
        ChatTab(
            info: ChatTabInfo(id: 's1', title: 'S', subtitle: ''),
            cliTeamName: '',
          )
          ..persistedSession = AppSession(
            sessionId: 's1',
            workspaceId: 'ws',
            folders: const [],
            sessionTeam: 'team-1',
            cliTeamName: 'default-native-team-3',
            createdAt: 0,
          );

    expect(tab.effectiveCliTeamName, 'default-native-team-3');
  });

  test('registerSession keys by session id; workspace scope filters', () {
    final store = ChatTabStore(storage: fakeHomeStorage())
      ..setActiveWorkspaceId('w1');
    store.registerSession(_tab('a'));
    store.registerSession(_tab('b'));

    expect(store.openTabs.length, 2);
    expect(store.getOpenTabBySessionId('b')!.cliTeamName, 'b');
    expect(store.tabsForWorkspace('w1').map((t) => t.info.id).toList(), [
      'a',
      'b',
    ]);
    store.setActiveWorkspaceId('w2');
    store.registerSession(_tab('c'));
    expect(store.tabsForWorkspace('w1').map((t) => t.info.id).toList(), [
      'a',
      'b',
    ]);
    expect(store.tabsForWorkspace('w2').map((t) => t.info.id).toList(), ['c']);
    expect(store.sessionsForWorkspace('w2'), ['c']);
  });

  test('removeSession drops the runtime', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    store.registerSession(_tab('a'));
    store.registerSession(_tab('b'));
    expect(store.removeSession('a')!.info.id, 'a');
    expect(store.getOpenTabBySessionId('a'), isNull);
    expect(store.removeSession('b')!.info.id, 'b');
    expect(store.hasOpenTabs, isFalse);
  });

  test('activeTab back-compat helper returns the first open runtime', () {
    final store = ChatTabStore(storage: fakeHomeStorage())
      ..registerSession(_tab('a'))
      ..registerSession(_tab('b'));
    expect(store.activeTab(99)!.info.id, 'a');
    expect(store.activeTab(-1)!.info.id, 'a');
  });

  test(
    'workingDirectoryAndAddDirsForTab resolves the selected member target',
    () {
      final store = ChatTabStore(storage: fakeHomeStorage());
      const folders = [
        WorkspaceFolder(path: '/main'),
        WorkspaceFolder(path: '/x'),
        WorkspaceFolder(path: '/remote', targetId: 'ssh:p1'),
      ];
      final workspace = Workspace(
        workspaceId: 'w1',
        folders: folders,
        createdAt: 0,
      );
      final session = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        folders: folders,
        memberTargets: const {'m1': 'ssh:p1'},
        createdAt: 1,
      );

      final tab = _tab('s1')..selectedMemberId = 'm1';
      final m1 = store.workingDirectoryAndAddDirsForTab(
        tab,
        [session],
        workspaces: [workspace],
      );
      expect(m1.$1, '/remote');
      expect(m1.$2, isEmpty);

      final tab2 = _tab('s1')..selectedMemberId = 'm2';
      final m2 = store.workingDirectoryAndAddDirsForTab(
        tab2,
        [session],
        workspaces: [workspace],
      );
      expect(m2.$1, '/main');
      expect(m2.$2, ['/x', '/remote']);
    },
  );

  test('defaultMemberId prefers team-lead', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    const team = TeamProfile(
      id: 't',
      name: 'T',
      members: [
        TeamMemberConfig(id: 'member-1', name: 'dev'),
        TeamMemberConfig(id: 'team-lead', name: 'team-lead'),
      ],
    );
    expect(store.defaultMemberId(team), 'team-lead');
    expect(store.hasOpenTabs, isFalse);
  });

  test('sessionForTab prefers in-memory snapshot over stale tab cache', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tab('s1')
      ..persistedSession = AppSession(
        sessionId: 's1',
        workspaceId: 'w1',
        folders: const [],
        launchState: AppSessionLaunchState.created,
        createdAt: 1,
      );
    final fresh = AppSession(
      sessionId: 's1',
      workspaceId: 'w1',
      folders: const [],
      launchState: AppSessionLaunchState.started,
      nativeSessionIds: const {'claude': 'native-1'},
      createdAt: 1,
    );

    expect(store.sessionForTab(tab, [fresh]), fresh);
    expect(store.sessionForTab(tab, [fresh])!.nativeSessionIds, const {
      'claude': 'native-1',
    });
  });
}
