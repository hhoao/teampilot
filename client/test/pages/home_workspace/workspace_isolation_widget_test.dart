import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/models/workspace_terminal_session_spec.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/workspace_terminal_registry.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/in_memory_filesystem.dart';

TerminalSession _testSession() => TerminalSession(
  executionCapabilities: AgentCatalog.instance.executionCapabilities,
  executable: '/bin/bash',
  validateLaunch: false,
  parseExecutable: false,
  fs: InMemoryFilesystem(),
);

ChatTab _tab(String id) => ChatTab(
  info: ChatTabInfo(id: id, title: id, subtitle: ''),
  cliTeamName: id,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('chat tabs do not leak across workspaces', () {
    final cubit = ChatCubit(
      cliToolRegistry: AgentCatalog.instance,
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      executableResolver: () => '/bin/true',
      automationRepository: testAutomationRepository(),
      storage: fakeHomeStorage(),
    );
    cubit.setActiveWorkspace('personal-A');
    cubit.tabStore.registerSession(_tab('a-sess'));
    expect(
      cubit.tabStore.tabsForWorkspace('personal-A').map((t) => t.info.id),
      ['a-sess'],
    );

    // Two personal workspaces (both empty teamId) must not see each other's tabs.
    cubit.setActiveWorkspace('personal-B');
    expect(cubit.tabStore.tabsForWorkspace('personal-B'), isEmpty);

    cubit.setActiveWorkspace('personal-A');
    expect(
      cubit.tabStore.tabsForWorkspace('personal-A').map((t) => t.info.id),
      ['a-sess'],
    );
    addTearDown(cubit.close);
  });

  test('terminal group survives a workspace switch and is restored', () {
    final reg = WorkspaceTerminalRegistry();
    final groupA = reg.groupFor('A');
    final entry = groupA.addEntry(
      cwd: '/tmp/a',
      spec: const WorkspaceTerminalLocalSpec('/bin/bash'),
      session: _testSession(),
      select: true,
    );

    // Switch to B (group A is untouched in the registry).
    reg.groupFor('B');

    // Switch back to A: same group, same entry, same session instance.
    final restored = reg.groupFor('A');
    expect(identical(restored, groupA), isTrue);
    expect(restored.entries.single.id, entry.id);
    expect(identical(restored.entries.single.session, entry.session), isTrue);

    // Closing A's workspace tab disposes it.
    reg.disposeWorkspace('A');
    expect(reg.groupFor('A').entries, isEmpty);
    reg.disposeAll();
  });
}
