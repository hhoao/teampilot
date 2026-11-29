// test/services/workbench/workbench_layout_persistence_test.dart
//
// Coordinator-level tests for Task 9 save/restore wiring: the debounced
// WorkbenchCubit.stream subscription, the at-most-once restore, and the
// session-id resolver. Time is driven with fakeAsync so the 500 ms debounce
// is deterministic; all IO goes through the in-memory fake filesystem.
import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show Axis;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/workbench_shell_descriptor.dart';
import 'package:teampilot/models/workspace_folder.dart';
import 'package:teampilot/models/workspace_terminal_session_spec.dart';
import 'package:teampilot/repositories/automation_repository.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot/repositories/workbench_layout_snapshot_repository.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot/services/terminal/workspace_terminal_registry.dart';
import 'package:teampilot/services/workbench/workbench_layout_persistence.dart';

import '../../support/in_memory_filesystem.dart'
    show InMemoryFilesystem, fakeHomeStorage;
import '../../support/post_frame_test_harness.dart';
import '../../support/rust_lib_test_init.dart';

const _root = '/tp-root';
const _ws = 'ws';
const _file = '$_root/workspace/workspaces/$_ws/workbench-layout.json';
final _sh1 = WorkbenchTabId.shell('sh1');
final _sh2 = WorkbenchTabId.shell('sh2');
final _sh3 = WorkbenchTabId.shell('sh3');

void main() {
  setUpAll(initRustLibForTests);
  // ChatCubit construction touches AppStorage-bound services.
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  /// Runs [body] inside fakeAsync with a started coordinator over a fresh
  /// in-memory filesystem.
  void withPersistence(
    void Function(
      FakeAsync async,
      InMemoryFilesystem fs,
      WorkbenchCubit workbench,
      ChatCubit chat,
      WorkbenchLayoutPersistence persistence,
    )
    body, {
    bool restoreTerminalSessions = true,
    WorkspaceTerminalRegistry? terminalRegistry,
  }) {
    fakeAsync((async) {
      final fs = InMemoryFilesystem();
      final layout = WorkspaceLayout(teampilotRoot: _root, fs: fs);
      final home = fakeHomeStorage(filesystem: fs, appDataRoot: _root);
      final workbench = WorkbenchCubit();
      final chat = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        storage: home,
        automationRepository: AutomationRepository(fs: fs, layout: layout),
      );
      final persistence = WorkbenchLayoutPersistence(
        workbench: workbench,
        chat: chat,
        storage: home,
        fs: fs,
        layout: layout,
        terminalRegistry: terminalRegistry,
        restoreTerminalSessions: () => restoreTerminalSessions,
      )..start();
      body(async, fs, workbench, chat, persistence);
    });
  }

  Map<String, WorkbenchShellDescriptor> descriptorsFor(WorkbenchCubit cubit) {
    final ids = <String>{};
    for (final layout in [cubit.centerLayout(_ws), cubit.floatingLayout(_ws)]) {
      for (final strip in layout.groups.values) {
        for (final tab in strip.order) {
          if (tab.kind == WorkbenchTabKind.shell) ids.add(tab.id);
        }
      }
    }
    return {
      for (final id in ids)
        id: const WorkbenchShellDescriptor(
          cwd: '/tmp',
          spec: WorkspaceTerminalLocalSpec('/bin/bash'),
        ),
    };
  }

  /// Persists [seeder]'s current layouts for [_ws] through the repository.
  void seedSnapshot(
    FakeAsync async,
    InMemoryFilesystem fs,
    WorkbenchCubit seeder, {
    Map<String, WorkbenchShellDescriptor>? shellSessions,
  }) {
    unawaited(
      WorkbenchLayoutSnapshotRepository(
        workspaceId: _ws,
        storage: fakeHomeStorage(filesystem: fs, appDataRoot: _root),
        fs: fs,
        layout: WorkspaceLayout(teampilotRoot: _root, fs: fs),
      ).save(
        seeder.centerLayout(_ws),
        seeder.floatingLayout(_ws),
        shellSessions: shellSessions ?? descriptorsFor(seeder),
      ),
    );
    async.flushMicrotasks();
  }

  test('first layout change after start is debounced-saved', () {
    withPersistence((async, fs, workbench, _, _) {
      // The very first mutation after start() must still be persisted —
      // bloc streams do not replay the current state to new listeners, so
      // the subscribe-time baseline seed (not an emission skip) is what
      // keeps the seed itself from being written.
      workbench.openFloating(_ws, _sh1);
      expect(fs.files.containsKey(_file), isFalse, reason: 'still debouncing');

      async.elapse(const Duration(milliseconds: 600));

      expect(fs.files.containsKey(_file), isTrue);
      final decoded = jsonDecode(fs.files[_file]!) as Map<String, Object?>;
      expect(decoded['version'], 2);
      final groups = (decoded['floating'] as Map)['groups'] as Map;
      // A tab id snapshot encodes as a [kind, id] pair (deep list equality —
      // `contains` would compare by identity).
      expect((groups.values.single as Map)['order'], [
        ['shell', 'sh1'],
      ]);
    });
  });

  test('changes coalesce within the debounce window', () {
    withPersistence((async, fs, workbench, _, _) {
      workbench.openFloating(_ws, _sh1);
      async.elapse(const Duration(milliseconds: 200));
      workbench.openFloating(_ws, _sh2);
      async.elapse(const Duration(milliseconds: 600));

      final decoded = jsonDecode(fs.files[_file]!) as Map<String, Object?>;
      final groups = (decoded['floating'] as Map)['groups'] as Map;
      expect((groups.values.single as Map)['order'], [
        ['shell', 'sh1'],
        ['shell', 'sh2'],
      ]);
    });
  });

  test('dispose cancels a pending debounce flush', () {
    withPersistence((async, fs, workbench, _, persistence) {
      workbench.openFloating(_ws, _sh1);
      async.elapse(const Duration(milliseconds: 200));
      unawaited(persistence.dispose());
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 2));
      expect(fs.files.containsKey(_file), isFalse);
    });
  });

  test('restore applies the snapshot once and re-arms after bar clear', () {
    withPersistence((async, fs, workbench, _, persistence) {
      // Seed a persisted snapshot: two floating tabs, one split group.
      final seeder = WorkbenchCubit()
        ..openFloating(_ws, _sh1)
        ..openFloating(_ws, _sh2)
        ..splitTab(
          _ws,
          _sh2,
          axis: Axis.vertical,
          before: false,
          floating: true,
        );
      seedSnapshot(async, fs, seeder);
      seeder.close();

      // Fresh app run: a new bar with one unrelated tab.
      workbench.openFloating(_ws, _sh3);
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      // The snapshot replaced the fresh bar's floating layout (whole-surface
      // view: the split focused the new group, so floatingOrder alone would
      // show only that group).
      expect(workbench.mergedFloatingStrip(_ws).order, [_sh1, _sh2]);
      expect(workbench.floatingLayout(_ws).groups.length, 2);

      // At-most-once: a second call does not reset later user changes.
      workbench.openFloating(_ws, _sh3);
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();
      expect(workbench.mergedFloatingStrip(_ws).order, [_sh1, _sh2, _sh3]);

      // Bar cleared (workspace tab closed) → restore is re-armed. The clear
      // emission is delivered on a microtask, so drain it before reopening
      // (in the app the reopen is separated by navigation + session load).
      workbench.clearWorkspace(_ws);
      async.flushMicrotasks();
      workbench.openFloating(_ws, _sh3);
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();
      expect(workbench.mergedFloatingStrip(_ws).order, [_sh1, _sh2]);
    });
  });

  test('restart hydration restores center and floating lock state', () {
    withPersistence((async, fs, workbench, _, persistence) {
      final seeder = WorkbenchCubit()
        ..openFile(_ws, '/one.dart')
        ..openFile(_ws, '/two.dart')
        ..splitTab(
          _ws,
          WorkbenchTabId.file('/two.dart'),
          axis: Axis.horizontal,
          before: false,
        )
        ..openFloating(_ws, _sh1)
        ..openFloating(_ws, _sh2)
        ..splitTab(
          _ws,
          _sh2,
          axis: Axis.vertical,
          before: false,
          floating: true,
        );
      final centerGroup = seeder.centerLayout(_ws).leafGroupIds.first;
      final floatingGroup = seeder.floatingLayout(_ws).leafGroupIds.last;
      seeder.toggleGroupLock(_ws, centerGroup);
      seeder.toggleGroupLock(_ws, floatingGroup, floating: true);
      seedSnapshot(async, fs, seeder);
      seeder.close();

      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      expect(workbench.centerLayout(_ws).lockedGroupIds, {centerGroup});
      expect(workbench.floatingLayout(_ws).lockedGroupIds, {floatingGroup});
    });
  });

  test('session tabs are pruned when ChatCubit cannot resolve them', () {
    withPersistence((async, fs, workbench, _, persistence) {
      // Persist a bar holding one session tab and one floating shell tab.
      final seeder = WorkbenchCubit()
        ..openSession(_ws, 's1')
        ..openFloating(_ws, _sh1);
      seedSnapshot(async, fs, seeder);
      seeder.close();

      workbench.openFloating(_ws, _sh2);
      // ChatCubit has no sessions and no open tabs → the session id does not
      // resolve and must be pruned; the shell tab survives.
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      expect(workbench.centerOrder(_ws), isEmpty);
      expect(workbench.floatingOrder(_ws), [_sh1]);
    });
  });

  test('restore after list-row hydrate keeps session tabs', () {
    withPersistence((async, fs, workbench, chat, persistence) {
      final seeder = WorkbenchCubit()
        ..openSession(_ws, 's1')
        ..openFloating(_ws, _sh1);
      seedSnapshot(async, fs, seeder);
      seeder.close();

      // List-row stubs (empty folders) still resolve session ids. Restore
      // before this ingest is the prune case above — WorkbenchLayoutPersistence
      // requires sessions rehydrated first so this reduced bar is not saved.
      chat.ingestWorkspaceSessionSnapshot(
        workspaces: [],
        sessions: [
          AppSession(
            sessionId: 's1',
            workspaceId: _ws,
            display: 'S one',
            createdAt: 1,
            updatedAt: 1,
          ),
        ],
      );

      workbench.openFloating(_ws, _sh2);
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      expect(workbench.centerOrder(_ws), [WorkbenchTabId.session('s1')]);
      expect(workbench.floatingOrder(_ws), [_sh1]);
    });
  });

  test(
    'resolved session tabs get a ChatTab registered so panes render content',
    () {
      withPersistence((async, fs, workbench, chat, persistence) {
        // Persist a two-group center layout over two session tabs.
        final seeder = WorkbenchCubit()
          ..openSession(_ws, 's1')
          ..openSession(_ws, 's2')
          ..splitTab(
            _ws,
            WorkbenchTabId.session('s2'),
            axis: Axis.horizontal,
            before: false,
          );
        seedSnapshot(async, fs, seeder);
        seeder.close();

        // App restart: sessions rehydrate into ChatState (the restore gate
        // awaits this), but nothing re-opens the tabs.
        chat.ingestWorkspaceSessionSnapshot(
          workspaces: [],
          sessions: [
            AppSession(
              sessionId: 's1',
              workspaceId: _ws,
              folders: const [WorkspaceFolder(path: '/tmp')],
              display: 'S one',
              createdAt: 1,
              updatedAt: 1,
            ),
            AppSession(
              sessionId: 's2',
              workspaceId: _ws,
              folders: const [WorkspaceFolder(path: '/tmp')],
              display: 'S two',
              createdAt: 2,
              updatedAt: 2,
            ),
          ],
        );

        unawaited(persistence.restoreForWorkspace(_ws));
        async.flushMicrotasks();

        // The layout restores…
        expect(workbench.centerLayout(_ws).groups.length, 2);
        // …and each restored session tab resolves to a ChatTab runtime, so
        // WorkbenchBody can find its session instead of painting blank.
        expect(chat.tabStore.getOpenTabBySessionId('s1'), isNotNull);
        expect(chat.tabStore.getOpenTabBySessionId('s2'), isNotNull);
      });
    },
  );

  test('restore without a snapshot leaves the bar untouched', () {
    withPersistence((async, _, workbench, _, persistence) {
      workbench.openFloating(_ws, _sh3);
      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();
      expect(workbench.floatingOrder(_ws), [_sh3]);
    });
  });

  test(
    'restore hydrates list-row persistedSession from session.json',
    () async {
      final fs = InMemoryFilesystem();
      final layout = WorkspaceLayout(teampilotRoot: _root, fs: fs);
      final home = fakeHomeStorage(filesystem: fs, appDataRoot: _root);
      final workbench = WorkbenchCubit();
      addTearDown(workbench.close);
      final repo = SessionRepository(
        registry: AgentCatalog.instance,
        rootDir: _root,
        storage: home,
      );
      final chat = ChatCubit(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        storage: home,
        automationRepository: AutomationRepository(fs: fs, layout: layout),
        sessionRepository: repo,
      );
      addTearDown(chat.close);
      final persistence = WorkbenchLayoutPersistence(
        workbench: workbench,
        chat: chat,
        storage: home,
        fs: fs,
        layout: layout,
      )..start();
      addTearDown(persistence.dispose);

      final ws = await repo.createWorkspace([
        const WorkspaceFolder(path: '/tmp'),
      ]);
      final created = (await repo.createSession(ws.workspaceId)).session;
      expect(created.folders, isNotEmpty);
      await chat.ensureSessionsForWorkspace(ws.workspaceId);
      expect(chat.sessionHasDocument(created.sessionId), isFalse);
      final listRow = chat.state.sessions.singleWhere(
        (s) => s.sessionId == created.sessionId,
      );
      expect(listRow.folders, isNotEmpty);
      expect(listRow.members, isEmpty);

      final seeder = WorkbenchCubit()
        ..openSession(ws.workspaceId, created.sessionId);
      await WorkbenchLayoutSnapshotRepository(
        workspaceId: ws.workspaceId,
        storage: home,
        fs: fs,
        layout: layout,
      ).save(
        seeder.centerLayout(ws.workspaceId),
        seeder.floatingLayout(ws.workspaceId),
      );
      seeder.close();

      await persistence.restoreForWorkspace(ws.workspaceId);

      expect(chat.sessionHasDocument(created.sessionId), isTrue);
      final tab = chat.tabStore.getOpenTabBySessionId(created.sessionId);
      expect(tab, isNotNull);
      expect(tab!.persistedSession?.folders, isNotEmpty);
    },
  );

  test('shell tabs are pruned when terminal restore is off', () {
    withPersistence((async, fs, workbench, _, persistence) {
      final seeder = WorkbenchCubit()
        ..openFile(_ws, '/one.dart')
        ..openFloating(_ws, _sh1);
      seedSnapshot(async, fs, seeder);
      seeder.close();

      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      expect(workbench.centerOrder(_ws), [WorkbenchTabId.file('/one.dart')]);
      expect(workbench.floatingOrder(_ws), isEmpty);
    }, restoreTerminalSessions: false);
  });

  test('shell tabs without a descriptor are pruned even when enabled', () {
    withPersistence((async, fs, workbench, _, persistence) {
      final seeder = WorkbenchCubit()..openFloating(_ws, _sh1);
      seedSnapshot(async, fs, seeder, shellSessions: const {});
      seeder.close();

      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();

      expect(workbench.floatingOrder(_ws), isEmpty);
    });
  });

  test('save derives live descriptors and preserves unactivated ones', () {
    final registry = WorkspaceTerminalRegistry();
    addTearDown(registry.disposeAll);
    withPersistence((async, fs, workbench, _, persistence) {
      final seeder = WorkbenchCubit()
        ..openFloating(_ws, _sh1)
        ..openFloating(_ws, _sh2);
      seedSnapshot(async, fs, seeder);
      seeder.close();

      unawaited(persistence.restoreForWorkspace(_ws));
      async.flushMicrotasks();
      expect(workbench.floatingOrder(_ws), [_sh1, _sh2]);

      // The lazy rebuild turned sh1 into a live entry (new id).
      final live = registry
          .groupFor(_ws)
          .addEntry(
            cwd: '/live',
            spec: const WorkspaceTerminalSshProfileSpec('p1'),
            session: TerminalSession(
              executionCapabilities:
                  AgentCatalog.instance.executionCapabilities,
              executable: '/bin/bash',
              validateLaunch: false,
              parseExecutable: false,
              fs: InMemoryFilesystem(),
            ),
            select: true,
          );
      workbench.replaceFloatingTabId(_ws, _sh1.id, live.id);
      expect(persistence.descriptorFor(_ws, _sh1.id), isNull);
      expect(persistence.descriptorFor(_ws, _sh2.id), isNotNull);

      async.elapse(const Duration(milliseconds: 600));
      final decoded = jsonDecode(fs.files[_file]!) as Map<String, Object?>;
      final shells = decoded['shellSessions'] as Map<String, Object?>;
      expect(shells.keys, {live.id, _sh2.id});
      expect((shells[live.id] as Map)['cwd'], '/live');
      expect(((shells[live.id] as Map)['spec'] as Map)['type'], 'sshProfile');
    }, terminalRegistry: registry);
  });

  test('a live registry entry keeps its shell tab even with restore off', () {
    final registry = WorkspaceTerminalRegistry();
    addTearDown(registry.disposeAll);
    withPersistence(
      (async, fs, workbench, _, persistence) {
        // A live entry's id IS the tab id (same process, workspace reopened),
        // so the snapshot is seeded with it and no descriptor.
        final live = registry
            .groupFor(_ws)
            .addEntry(
              cwd: '/tmp',
              spec: const WorkspaceTerminalLocalSpec('/bin/bash'),
              session: TerminalSession(
                executionCapabilities:
                    AgentCatalog.instance.executionCapabilities,
                executable: '/bin/bash',
                validateLaunch: false,
                parseExecutable: false,
                fs: InMemoryFilesystem(),
              ),
              select: true,
            );
        final shell = WorkbenchTabId.shell(live.id);
        final seeder = WorkbenchCubit()..openFloating(_ws, shell);
        seedSnapshot(async, fs, seeder, shellSessions: const {});
        seeder.close();

        unawaited(persistence.restoreForWorkspace(_ws));
        async.flushMicrotasks();

        expect(workbench.floatingOrder(_ws), [shell]);
      },
      restoreTerminalSessions: false,
      terminalRegistry: registry,
    );
  });
}
