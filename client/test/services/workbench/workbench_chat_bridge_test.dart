// test/services/workbench/workbench_chat_bridge_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';

import '../../support/fake_terminal_session.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';
import 'package:teampilot/services/host/agent_catalog.dart';

const _ws = 'ws';
final _s1 = WorkbenchTabId.session('s1');

void main() {
  late WorkbenchCubit cubit;
  late ChatCubit chat;
  late WorkbenchChatBridge bridge;
  setUp(() {
    setUpTestAppStorage();
    cubit = WorkbenchCubit();
    chat = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => '/bin/true',
      automationRepository: testAutomationRepository(),
      storage: testHomeStorage,
    );
    bridge = WorkbenchChatBridge(workbench: cubit, chat: chat);
  });
  tearDown(() async {
    await chat.close();
    await cubit.close();
  });

  group('WorkbenchChatBridge.onSessionTabOpened', () {
    test('feeds a session open into the bar and activates it', () {
      bridge.onSessionTabOpened(_ws, 's1', preview: false);
      final center = cubit.centerFocusedStrip(_ws);
      expect(center.order, [_s1]);
      expect(center.activeId, _s1);
      expect(center.previewIds, isEmpty);
    });

    test('preview: true surfaces the tab as a preview', () {
      bridge.onSessionTabOpened(_ws, 's1', preview: true);
      final center = cubit.centerFocusedStrip(_ws);
      expect(center.order, [_s1]);
      expect(center.activeId, _s1);
      expect(center.previewIds, {_s1});
    });

    test('activate: false appends without activating', () {
      bridge.onSessionTabOpened(_ws, 's1', preview: false, activate: false);
      final center = cubit.centerFocusedStrip(_ws);
      expect(center.order, [_s1]);
      expect(center.activeId, isNull);
    });

    test('tears down a preview replaced in place', () async {
      chat.tabStore.setActiveWorkspaceId('ws-1');
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'A', title: 'a', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        ),
      );
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'B', title: 'b', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        ),
      );

      bridge.onSessionTabOpened('ws-1', 'A', preview: true);
      bridge.onSessionTabOpened('ws-1', 'B', preview: true);
      await pumpEventQueue();

      expect(chat.tabStore.getOpenTabBySessionId('B'), isNotNull);
      // A was replaced in place by B and must not linger as an orphan runtime.
      expect(chat.tabStore.getOpenTabBySessionId('A'), isNull);
    });

    test('running session replaced in the preview slot is re-pinned, not torn '
        'down', () async {
      chat.tabStore.setActiveWorkspaceId('ws-1');
      final running = FakeTerminalSession(fs: InMemoryFilesystem());
      running.connect(workingDirectory: '/tmp');
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'A', title: 'a', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        )..resumeSession = running,
      );
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'B', title: 'b', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        ),
      );

      bridge.onSessionTabOpened('ws-1', 'A', preview: true);
      bridge.onSessionTabOpened('ws-1', 'B', preview: true);
      await pumpEventQueue();

      // A is running: it must survive the preview replace and re-pin into
      // the bar without stealing activation from B.
      expect(chat.tabStore.getOpenTabBySessionId('A'), isNotNull);
      final center = cubit.centerFocusedStrip('ws-1');
      final aTab = WorkbenchTabId.session('A');
      expect(center.contains(aTab), isTrue);
      expect(center.previewIds, isNot(contains(aTab)));
      expect(center.activeId, WorkbenchTabId.session('B'));
    });
  });

  group('WorkbenchChatBridge.promoteSessionTab', () {
    test('drops the tab out of the replaceable-preview slot', () {
      bridge.onSessionTabOpened(_ws, 's1', preview: true);
      expect(cubit.centerFocusedStrip(_ws).previewIds, {_s1});

      bridge.promoteSessionTab(_ws, 's1');

      final center = cubit.centerFocusedStrip(_ws);
      expect(center.order, [_s1]);
      expect(center.previewIds, isEmpty);
    });

    test('a promoted session survives the next preview open', () async {
      chat.tabStore.setActiveWorkspaceId('ws-1');
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'A', title: 'a', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        ),
      );
      chat.tabStore.registerSession(
        ChatTab(
          info: ChatTabInfo(id: 'B', title: 'b', subtitle: ''),
          cliTeamName: '',
          workspaceId: 'ws-1',
        ),
      );

      bridge.onSessionTabOpened('ws-1', 'A', preview: true);
      // The operator sent a message in A — commit it out of the preview slot.
      bridge.promoteSessionTab('ws-1', 'A');
      bridge.onSessionTabOpened('ws-1', 'B', preview: true);
      await pumpEventQueue();

      expect(
        cubit.centerFocusedStrip('ws-1').contains(WorkbenchTabId.session('A')),
        isTrue,
      );
      expect(chat.tabStore.getOpenTabBySessionId('A'), isNotNull);
    });
  });

  group('WorkbenchChatBridge.replacedPreviewTeardown', () {
    test('fires for a replaced non-session preview', () {
      final teardowns = <(String, WorkbenchTabId)>[];
      final localBridge = WorkbenchChatBridge(
        workbench: cubit,
        chat: chat,
        replacedPreviewTeardown: (workspaceId, replaced) {
          teardowns.add((workspaceId, replaced));
        },
      );
      cubit.openFile(_ws, '/a.txt', preview: true);
      localBridge.onSessionTabOpened(_ws, 's1', preview: true);

      expect(teardowns, [(_ws, WorkbenchTabId.file('/a.txt'))]);
    });

    test('does not fire for a replaced session preview', () async {
      final teardowns = <WorkbenchTabId>[];
      final localBridge = WorkbenchChatBridge(
        workbench: cubit,
        chat: chat,
        replacedPreviewTeardown: (workspaceId, replaced) {
          teardowns.add(replaced);
        },
      );
      localBridge.onSessionTabOpened(_ws, 's1', preview: true);
      localBridge.onSessionTabOpened(_ws, 's2', preview: true);
      await pumpEventQueue();

      expect(teardowns, isEmpty);
    });
  });
}
