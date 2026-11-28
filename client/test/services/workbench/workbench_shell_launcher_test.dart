import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/floating_workspace/floating_panel_visibility.dart';
import 'package:teampilot/cubits/floating_workspace/floating_workspace_cubit.dart';
import 'package:teampilot/cubits/layout_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/models/workbench_shell_descriptor.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_terminal_session_spec.dart';
import 'package:teampilot/repositories/ssh_credential_store.dart';
import 'package:teampilot/repositories/ssh_known_host_repository.dart';
import 'package:teampilot/repositories/ssh_profile_repository.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/terminal_transport_factory.dart';
import 'package:teampilot/services/terminal/workspace_shell_connector.dart';
import 'package:teampilot/services/terminal/workspace_terminal_connect_coordinator.dart';
import 'package:teampilot/services/terminal/workspace_terminal_registry.dart';
import 'package:teampilot/services/terminal/workspace_terminal_session_ops.dart';
import 'package:teampilot/services/workbench/workbench_shell_launcher.dart';

import '../../support/post_frame_test_harness.dart';
import '../../support/rust_lib_test_init.dart';
import '../../support/in_memory_filesystem.dart';

TerminalSession _testSession() => TerminalSession(
  executionCapabilities: AgentCatalog.instance.executionCapabilities,
  executable: '/bin/bash',
  validateLaunch: false,
  parseExecutable: false,
  fs: InMemoryFilesystem(),
);

class _FakeSessionOps extends WorkspaceTerminalSessionOps {
  @override
  Future<WorkspaceTerminalEntry> createEntry({
    required WorkspaceTerminalGroup group,
    required WorkspaceShellConnector connector,
    required String cwd,
    required WorkspaceTerminalSessionSpec spec,
    required bool select,
    String titleLabel = '',
    bool followWorkspace = false,
  }) async {
    return group.addEntry(
      cwd: cwd,
      spec: spec,
      session: _testSession(),
      select: select,
      titleLabel: titleLabel.isNotEmpty ? titleLabel : 'Local',
      followWorkspace: followWorkspace,
    );
  }

  @override
  Future<void> connectEntry({
    required WorkspaceTerminalGroup group,
    required WorkspaceTerminalEntry entry,
    required WorkspaceTerminalConnectCoordinator connectCoordinator,
    required TerminalTheme theme,
    required String sshConnectFailedMessage,
    VoidCallback? onStateChanged,
    bool Function()? mounted,
  }) async {}
}

/// Counts deferred connects so a deleted post-frame block cannot go unnoticed.
class _CountingConnectSessionOps extends _FakeSessionOps {
  int connectCount = 0;

  @override
  Future<void> connectEntry({
    required WorkspaceTerminalGroup group,
    required WorkspaceTerminalEntry entry,
    required WorkspaceTerminalConnectCoordinator connectCoordinator,
    required TerminalTheme theme,
    required String sshConnectFailedMessage,
    VoidCallback? onStateChanged,
    bool Function()? mounted,
  }) async {
    connectCount++;
  }
}

/// Closes the persisted tab while `createEntry` is in flight, then creates the
/// entry anyway — the mid-restore close race from the review finding.
class _CloseDuringCreateSessionOps extends _FakeSessionOps {
  _CloseDuringCreateSessionOps(this.closePersistedTab);

  final Future<void> Function() closePersistedTab;

  @override
  Future<WorkspaceTerminalEntry> createEntry({
    required WorkspaceTerminalGroup group,
    required WorkspaceShellConnector connector,
    required String cwd,
    required WorkspaceTerminalSessionSpec spec,
    required bool select,
    String titleLabel = '',
    bool followWorkspace = false,
  }) async {
    await closePersistedTab();
    return super.createEntry(
      group: group,
      connector: connector,
      cwd: cwd,
      spec: spec,
      select: select,
      titleLabel: titleLabel,
      followWorkspace: followWorkspace,
    );
  }
}

class _StubConnector extends WorkspaceShellConnector {
  _StubConnector()
    : super(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        transportFactory: TerminalTransportFactory(
          sshProfileRepository: SshProfileRepository(storage: testHomeStorage),
          sshCredentialStore: InMemorySshCredentialStore(),
          sshKnownHostRepository: InMemorySshKnownHostRepository(),
        ),
        sshProfileRepository: SshProfileRepository(storage: testHomeStorage),
      );
}

WorkbenchShellLauncher _launcher({
  required ChatCubit chat,
  required WorkbenchCubit workbench,
  required FloatingWorkspaceCubit floating,
  required WorkspaceTerminalRegistry registry,
  WorkspaceTerminalSessionOps? sessionOps,
}) {
  return WorkbenchShellLauncher(
    floating: floating,
    workbench: workbench,
    chat: chat,
    registry: registry,
    connector: _StubConnector(),
    layout: LayoutCubit(),
    sessionOps: sessionOps ?? _FakeSessionOps(),
    fallbackLocalShell: () => '/bin/bash',
    platformBrightness: () => Brightness.dark,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initRustLibForTests);
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  group('resolveMostRecentFloatingShell', () {
    test('prefers active terminal tab payload', () {
      final shell = resolveMostRecentFloatingShell(
        order: [WorkbenchTabId.shell('e1'), WorkbenchTabId.shell('e2')],
        activeId: WorkbenchTabId.shell('e1'),
      );
      expect(shell, WorkbenchTabId.shell('e1'));
    });

    test('falls back to last terminal tab then registry active', () {
      expect(
        resolveMostRecentFloatingShell(
          order: [
            WorkbenchTabId.file('/a'),
            WorkbenchTabId.shell('e1'),
            WorkbenchTabId.shell('e2'),
          ],
          activeId: WorkbenchTabId.file('/a'),
        ),
        WorkbenchTabId.shell('e2'),
      );
      expect(
        resolveMostRecentFloatingShell(
          order: const <WorkbenchTabId>[],
          activeId: null,
          registryActiveEntryId: 'reg-1',
        ),
        WorkbenchTabId.shell('reg-1'),
      );
    });
  });

  group('resolveWorkbenchShellToggle', () {
    test('returns null when workspaceId is empty', () {
      expect(
        resolveWorkbenchShellToggle(
          workspaceId: '  ',
          resolveMostRecentShell: (_) => WorkbenchTabId.shell('e1'),
        ),
        isNull,
      );
    });

    test('selects most recent shell when present', () {
      final shell = WorkbenchTabId.shell('e1');
      final plan = resolveWorkbenchShellToggle(
        workspaceId: 'ws',
        resolveMostRecentShell: (id) {
          expect(id, 'ws');
          return shell;
        },
      );
      expect(plan, isNotNull);
      expect(plan!.action, WorkbenchShellToggleAction.selectExisting);
      expect(plan.existing, shell);
    });

    test('plans create when no shell tab exists', () {
      final plan = resolveWorkbenchShellToggle(
        workspaceId: 'ws',
        resolveMostRecentShell: (_) => null,
      );
      expect(plan, isNotNull);
      expect(plan!.action, WorkbenchShellToggleAction.createDefault);
      expect(plan.existing, isNull);
      expect(plan.workspaceId, 'ws');
    });
  });

  group('WorkbenchShellLauncher.openAndSelect', () {
    late ChatCubit chat;
    late WorkbenchCubit workbench;
    late FloatingWorkspaceCubit floating;
    late WorkspaceTerminalRegistry registry;

    setUp(() {
      chat = testChatCubit(executableResolver: () => 'true');
      workbench = WorkbenchCubit();
      floating = FloatingWorkspaceCubit();
      registry = WorkspaceTerminalRegistry();
    });

    tearDown(() async {
      await chat.close();
      await workbench.close();
      await floating.close();
      registry.disposeAll();
    });

    test(
      'creates registry entry and floating tab, not workbench shell',
      () async {
        final launcher = _launcher(
          chat: chat,
          workbench: workbench,
          floating: floating,
          registry: registry,
        );

        final entry = await launcher.openAndSelect(
          workspaceId: 'ws',
          tabScopeId: 'ws',
          cwd: '/tmp/proj',
          spec: const WorkspaceTerminalLocalSpec('/bin/bash'),
        );

        expect(entry, isNotNull);
        expect(registry.groupFor('ws').entries.map((e) => e.id), [entry!.id]);
        expect(floating.state.visibility, FloatingPanelVisibility.open);
        expect(floating.state.activeWorkspaceId, 'ws');
        expect(workbench.mergedFloatingStrip('ws').order, [
          WorkbenchTabId.shell(entry.id),
        ]);
        expect(
          workbench
              .centerOrder('ws')
              .where((t) => t.kind == WorkbenchTabKind.shell),
          isEmpty,
        );
      },
    );

    test('openAtPath opens shell tab at file parent directory', () async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );

      const filePath = '/tmp/proj/lib/main.dart';
      final ok = await launcher.openAtPath(
        workspaceId: 'ws',
        targetPath: filePath,
        isDirectory: false,
      );

      expect(ok, isTrue);
      final entry = registry.groupFor('ws').entries.single;
      expect(entry.cwd, '/tmp/proj/lib');
      expect(workbench.mergedFloatingStrip('ws').order, [
        WorkbenchTabId.shell(entry.id),
      ]);
    });

    test('SSH spec does not store a local-only workspace cwd', () async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );

      const localCwd = '/home/hhoa/git/quanzhi/audit-apiv2';
      final entry = await launcher.openAndSelect(
        workspaceId: 'ws',
        tabScopeId: 'ws',
        cwd: localCwd,
        spec: const WorkspaceTerminalSshProfileSpec('profile-1'),
        folders: const [WorkspaceFolder(path: localCwd)],
      );

      expect(entry, isNotNull);
      expect(entry!.cwd, isEmpty);
      expect(entry.followWorkspace, isFalse);
    });

    test('openSshProfileTerminal allows an empty remote cwd', () async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );

      final entry = await launcher.openSshProfileTerminal(
        workspaceId: 'ws',
        profileId: 'profile-1',
      );

      expect(entry, isNotNull);
      expect(entry!.cwd, isEmpty);
      expect(entry.spec, const WorkspaceTerminalSshProfileSpec('profile-1'));
      expect(floating.state.visibility, FloatingPanelVisibility.open);
      expect(floating.state.activeWorkspaceId, 'ws');
    });

    test(
      'folder-pinned local spec launches at that folder, not primary',
      () async {
        final launcher = _launcher(
          chat: chat,
          workbench: workbench,
          floating: floating,
          registry: registry,
        );

        // Multi-root workspace: primary /work/alpha, extra /work/beta. A menu
        // item pinned to /work/beta must land the entry cwd there.
        final entry = await launcher.openAndSelect(
          workspaceId: 'ws',
          tabScopeId: 'ws',
          cwd: '/work/beta',
          spec: const WorkspaceTerminalLocalSpec('/bin/bash'),
          folders: const [
            WorkspaceFolder(path: '/work/alpha'),
            WorkspaceFolder(path: '/work/beta'),
          ],
        );

        expect(entry, isNotNull);
        expect(entry!.cwd, '/work/beta');
        expect(entry.followWorkspace, isTrue);
      },
    );
  });

  group('WorkbenchShellLauncher.restorePersistedShell', () {
    late ChatCubit chat;
    late WorkbenchCubit workbench;
    late FloatingWorkspaceCubit floating;
    late WorkspaceTerminalRegistry registry;

    setUp(() {
      chat = testChatCubit(executableResolver: () => 'true');
      workbench = WorkbenchCubit();
      floating = FloatingWorkspaceCubit();
      registry = WorkspaceTerminalRegistry();
    });

    tearDown(() async {
      await chat.close();
      await workbench.close();
      await floating.close();
      registry.disposeAll();
    });

    testWidgets('creates the entry and retargets the persisted tab', (
      tester,
    ) async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );
      workbench.openFloating('ws', WorkbenchTabId.shell('persisted'));

      await launcher.restorePersistedShell(
        workspaceId: 'ws',
        tabId: 'persisted',
        descriptor: const WorkbenchShellDescriptor(
          cwd: '/tmp/proj',
          spec: WorkspaceTerminalLocalSpec('/bin/bash'),
        ),
      );
      await tester.pump();

      final entry = registry.groupFor('ws').entries.single;
      expect(entry.cwd, '/tmp/proj');
      expect(entry.spec, const WorkspaceTerminalLocalSpec('/bin/bash'));
      expect(registry.groupFor('ws').activeId, entry.id);
      expect(workbench.mergedFloatingStrip('ws').order, [
        WorkbenchTabId.shell(entry.id),
      ]);
    });

    testWidgets('a live entry short-circuits without creating a new one', (
      tester,
    ) async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );
      final entry = registry
          .groupFor('ws')
          .addEntry(
            cwd: '/tmp',
            spec: const WorkspaceTerminalLocalSpec('/bin/bash'),
            session: _testSession(),
            select: false,
          );
      workbench.openFloating('ws', WorkbenchTabId.shell(entry.id));

      await launcher.restorePersistedShell(
        workspaceId: 'ws',
        tabId: entry.id,
        descriptor: const WorkbenchShellDescriptor(
          cwd: '/elsewhere',
          spec: WorkspaceTerminalLocalSpec('/bin/zsh'),
        ),
      );
      await tester.pump();

      expect(registry.groupFor('ws').entries, hasLength(1));
      expect(registry.groupFor('ws').activeId, entry.id);
    });

    testWidgets('schedules exactly one deferred connect for the new entry', (
      tester,
    ) async {
      final sessionOps = _CountingConnectSessionOps();
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
        sessionOps: sessionOps,
      );
      workbench.openFloating('ws', WorkbenchTabId.shell('persisted'));

      await launcher.restorePersistedShell(
        workspaceId: 'ws',
        tabId: 'persisted',
        descriptor: const WorkbenchShellDescriptor(
          cwd: '/tmp/proj',
          spec: WorkspaceTerminalLocalSpec('/bin/bash'),
        ),
      );

      // "Tab first, transport next": nothing connects before a frame paints.
      expect(sessionOps.connectCount, 0);

      tester.binding.scheduleFrame();
      await tester.pump();

      expect(sessionOps.connectCount, 1);
      final entry = registry.groupFor('ws').entries.single;
      expect(entry.followWorkspace, isFalse);
    });

    testWidgets('drops the created entry when its tab closes mid-restore', (
      tester,
    ) async {
      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
        sessionOps: _CloseDuringCreateSessionOps(
          () => workbench.close('ws', WorkbenchTabId.shell('persisted')),
        ),
      );
      workbench.openFloating('ws', WorkbenchTabId.shell('persisted'));

      await launcher.restorePersistedShell(
        workspaceId: 'ws',
        tabId: 'persisted',
        descriptor: const WorkbenchShellDescriptor(
          cwd: '/tmp/proj',
          spec: WorkspaceTerminalLocalSpec('/bin/bash'),
        ),
      );

      tester.binding.scheduleFrame();
      await tester.pump();

      expect(registry.groupFor('ws').entries, isEmpty);
      expect(workbench.mergedFloatingStrip('ws').order, isEmpty);
    });
  });

  group('WorkbenchShellLauncher.focusOrCreateDefaultShell', () {
    late ChatCubit chat;
    late WorkbenchCubit workbench;
    late FloatingWorkspaceCubit floating;
    late WorkspaceTerminalRegistry registry;

    setUp(() {
      chat = testChatCubit(executableResolver: () => 'true');
      workbench = WorkbenchCubit();
      floating = FloatingWorkspaceCubit();
      registry = WorkspaceTerminalRegistry();
    });

    tearDown(() async {
      await chat.close();
      await workbench.close();
      await floating.close();
      registry.disposeAll();
    });

    test('selectExisting focuses floating tab, not workbench', () async {
      chat.setActiveWorkspace('ws');
      floating.setActiveWorkspace('ws');
      workbench.openShell('ws', 'e1');
      workbench.openShell('ws', 'e2');
      workbench.activate('ws', WorkbenchTabId.shell('e1'));
      floating.minimize();

      final launcher = _launcher(
        chat: chat,
        workbench: workbench,
        floating: floating,
        registry: registry,
      );
      await launcher.focusOrCreateDefaultShell();

      expect(floating.state.visibility, FloatingPanelVisibility.open);
      expect(workbench.floatingActiveId('ws'), WorkbenchTabId.shell('e1'));
      expect(
        workbench
            .centerOrder('ws')
            .where((t) => t.kind == WorkbenchTabKind.shell),
        isEmpty,
      );
      expect(registry.groupFor('ws').entries, isEmpty);
    });
  });
}
