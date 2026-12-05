import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_ui/shared_ui.dart';
import 'package:teampilot/cubits/agent_attention_cubit.dart';
import 'package:teampilot/cubits/automation_cubit.dart';
import 'package:teampilot/cubits/automation_state.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/cubits/chat_cubit.dart';
import 'package:teampilot/cubits/seat_lease_cubit.dart';
import 'package:teampilot/cubits/session/session_phase.dart';
import 'package:teampilot/cubits/session_groups_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_cubit.dart';
import 'package:teampilot/cubits/workbench/workbench_tab.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/models/automation.dart';
import 'package:teampilot/models/session_activity.dart';
import 'package:teampilot/models/session_group.dart';
import 'package:teampilot/repositories/session_repository.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/workbench/workbench_chat_bridge.dart';
import 'package:teampilot/utils/ui/app_keys.dart';
import 'package:teampilot/widgets/light_hover_row.dart';
import 'package:teampilot/widgets/session_working_spinner.dart';
import 'package:teampilot/widgets/sidebar_session_tile.dart';

import '../support/post_frame_test_harness.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot/l10n/l10n_compat.dart';

final _session = AppSession(
  sessionId: 'sess-1',
  workspaceId: 'ws1',
  createdAt: 1,
  updatedAt: 1,
);

Automation _sessionAutomation() {
  return Automation(
    id: 'auto-1',
    name: 'Ping',
    action: AutomationAction.scheduledMessage,
    workspaceId: 'ws1',
    sessionId: 'sess-1',
    message: 'hello',
    preset: AutomationSchedulePreset.daily,
    hourMinute: '09:00',
    timezone: 'UTC',
    dtstartMs: 1,
    enabled: true,
    createdAtMs: 1,
    updatedAtMs: 1,
  );
}

class _RecordingChatCubit extends ChatCubit {
  _RecordingChatCubit({super.seatLeaseCubit})
    : super(
        cliToolRegistry: AgentCatalog.instance,
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
        automationRepository: testAutomationRepository(),
        storage: testHomeStorage,
      );

  final workbenchViews = <(String, SessionWorkbenchView)>[];
  final selectedMembers = <String>[];
  final activeSessionAtSelectMember = <String?>[];
  final eventOrder = <String>[];

  @override
  void setSessionWorkbenchView(String sessionId, SessionWorkbenchView view) {
    eventOrder.add('workbench:$sessionId');
    workbenchViews.add((sessionId, view));
    super.setSessionWorkbenchView(sessionId, view);
  }

  @override
  void selectMember(String memberId, {String? tabScopeId}) {
    eventOrder.add('selectMember:$memberId');
    activeSessionAtSelectMember.add(activeTab?.info.id);
    selectedMembers.add(memberId);
    super.selectMember(memberId);
  }
}

class _ArchiveRecordingChatCubit extends _RecordingChatCubit {
  final archivedSessionIds = <String>[];
  final unarchivedSessionIds = <String>[];
  final deletedSessionIds = <String>[];
  final closedSessionIds = <String>[];

  @override
  Future<void> archiveSession(String sessionId) async {
    archivedSessionIds.add(sessionId);
  }

  @override
  Future<void> unarchiveSession(String sessionId) async {
    unarchivedSessionIds.add(sessionId);
  }

  @override
  Future<void> deleteSession(SessionRepository repo, String sessionId) async {
    deletedSessionIds.add(sessionId);
  }

  @override
  void closeSessionTab(String sessionId) {
    closedSessionIds.add(sessionId);
  }
}

class _DuplicateRecordingChatCubit extends _RecordingChatCubit {
  _DuplicateRecordingChatCubit(this.recordedCalls);

  final List<String> recordedCalls;

  @override
  Future<AppSession> duplicateSession(
    SessionRepository repo,
    String sourceSessionId, {
    required String newDisplayTitle,
  }) async {
    recordedCalls.add(sourceSessionId);
    return AppSession(
      sessionId: 'sess-1-fork',
      workspaceId: 'ws1',
      display: newDisplayTitle,
      createdAt: 1,
    );
  }
}

/// Duplicate round-trip blocked on a completer, so the tile's in-flight
/// window can be observed.
class _GatedDuplicateChatCubit extends _RecordingChatCubit {
  final gate = Completer<void>();
  var calls = 0;

  @override
  Future<AppSession> duplicateSession(
    SessionRepository repo,
    String sourceSessionId, {
    required String newDisplayTitle,
  }) async {
    calls++;
    await gate.future;
    return AppSession(
      sessionId: 'sess-1-fork',
      workspaceId: 'ws1',
      display: newDisplayTitle,
      createdAt: 1,
    );
  }
}

Widget _host({
  required ChatCubit chatCubit,
  required AutomationCubit automationCubit,
  required SessionRepository sessionRepository,
  required AgentAttentionCubit attentionCubit,
  SessionGroupsCubit? groupsCubit,
  Widget? child,
  FutureOr<void> Function()? onTap,
  Locale? locale,
  ThemeData? theme,
}) {
  return MaterialApp(
    locale: locale,
    theme: theme,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: appLocalizationsSupportedLocales,
    home: MultiRepositoryProvider(
      providers: [
        RepositoryProvider<SessionRepository>.value(value: sessionRepository),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<ChatCubit>.value(value: chatCubit),
          BlocProvider<AutomationCubit>.value(value: automationCubit),
          BlocProvider<AgentAttentionCubit>.value(value: attentionCubit),
          if (groupsCubit != null)
            BlocProvider<SessionGroupsCubit>.value(value: groupsCubit),
        ],
        child: Scaffold(
          body:
              child ??
              SidebarSessionTile(session: _session, onTap: onTap ?? () {}),
        ),
      ),
    ),
  );
}

(AgentAttentionCubit, AutomationCubit) _tileCubits() {
  final attention = AgentAttentionCubit(pruneInterval: null);
  final automation = testAutomationCubit();
  return (attention, automation);
}

Future<SessionGroupsCubit> _groupsCubit(
  WidgetTester tester,
  List<SessionGroup> groups,
) async {
  final cubit = SessionGroupsCubit(storage: testHomeStorage);
  // Repository reads use real dart:io; under testWidgets they only complete
  // inside runAsync.
  await tester.runAsync(() => cubit.load(_session.workspaceId));
  cubit.emit(cubit.state.copyWith(groups: groups));
  return cubit;
}

/// Records renames without touching disk, so the tile's rename round-trip can
/// complete inside [testWidgets] (real file IO only finishes in runAsync).
class _RenameRecordingRepo extends SessionRepository {
  _RenameRecordingRepo()
    : super(registry: AgentCatalog.instance, storage: testHomeStorage);

  final renamed = <String, String>{};

  @override
  Future<void> renameSession(String sessionId, String newName) async {
    renamed[sessionId] = newName;
  }
}

Future<void> _openHoverOverflowMenu(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await tester.pump();
  await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.more_horiz));
  await tester.pumpAndSettle();
}

Future<void> _openContextMenu(WidgetTester tester) async {
  await tester.tap(
    find.byType(SidebarSessionTile),
    buttons: kSecondaryMouseButton,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _dismissContextMenu(WidgetTester tester) async {
  // Tap the modal barrier to close the popup menu overlay.
  await tester.tapAt(const Offset(1, 1));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  testWidgets('open session shows close on hover and in context menu', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chatCubit = _ArchiveRecordingChatCubit();
    // Close actions apply to sessions with an open workbench tab
    // (see _sessionHasOpenTab): register one with a pending member connect.
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      )..membersPendingConnect.add('member-1'),
    );
    chatCubit.applyState(
      chatCubit.state.copyWith(
        sessionActivities: {_session.sessionId: const SessionActivity()},
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.closeConversation), findsOneWidget);
    await tester.tap(find.text(l10n.closeConversation));
    await tester.pump();
    expect(chatCubit.closedSessionIds, ['sess-1']);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(chatCubit.closedSessionIds, ['sess-1', 'sess-1']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('open session context menu toggles its workbench group lock', (
    tester,
  ) async {
    final chatCubit = _ArchiveRecordingChatCubit();
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    var locked = false;
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        child: SidebarSessionTile(
          session: _session,
          workbenchGroupLocked: locked,
          onToggleWorkbenchGroupLock: () => locked = !locked,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    expect(find.text('Lock Group'), findsOneWidget);
    await tester.tap(find.text('Lock Group'));
    await tester.pump();
    expect(locked, isTrue);
  });

  testWidgets('Android long press opens the workbench group lock action', (
    tester,
  ) async {
    final chatCubit = _ArchiveRecordingChatCubit();
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    var toggles = 0;
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        theme: ThemeData(platform: TargetPlatform.android),
        child: SidebarSessionTile(
          session: _session,
          workbenchGroupLocked: false,
          onToggleWorkbenchGroupLock: () => toggles++,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    await tester.longPress(find.byType(SidebarSessionTile));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Lock Group'), findsOneWidget);
    await tester.tap(find.text('Lock Group'));
    await tester.pump();
    expect(toggles, 1);
  });

  testWidgets('archived session rows omit workbench group lock actions', (
    tester,
  ) async {
    final chatCubit = _ArchiveRecordingChatCubit();
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        child: SidebarSessionTile(
          session: _session.copyWith(archived: true),
          archiveMode: true,
          workbenchGroupLocked: false,
          onToggleWorkbenchGroupLock: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    expect(find.text('Lock Group'), findsNothing);
    expect(find.text('Unlock Group'), findsNothing);
  });

  testWidgets('open tab without running terminal still shows close actions', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chatCubit = _ArchiveRecordingChatCubit();
    // Tab is open but idle: no live terminal, no pending connect, not busy.
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(chatCubit.closedSessionIds, ['sess-1']);

    await _openContextMenu(tester);
    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.closeConversation), findsOneWidget);
    await _dismissContextMenu(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('archive mode with open tab shows close action', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chatCubit = _ArchiveRecordingChatCubit();
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: _session.sessionId, title: 't', subtitle: ''),
        cliTeamName: _session.sessionId,
      ),
    );
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    final archived = _session.copyWith(archived: true, display: 'Old chat');

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        child: SidebarSessionTile(
          session: archived,
          archiveMode: true,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(chatCubit.closedSessionIds, ['sess-1']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('idle session without open tab hides close actions', (
    tester,
  ) async {
    final chatCubit = _ArchiveRecordingChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.closeConversation), findsNothing);
    await _dismissContextMenu(tester);
  });

  testWidgets('background lease shows the breathing hourglass', (tester) async {
    final leases = SeatLeaseCubit(pruneInterval: null);
    final chatCubit = _RecordingChatCubit(seatLeaseCubit: leases);
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    addTearDown(leases.close);

    leases.acquire(
      sessionId: _session.sessionId,
      memberId: 'm1',
      lease: SeatLease(
        kind: SeatLeaseKind.inFlightTask,
        id: 't1',
        acquiredAt: DateTime.utc(2026, 10, 15),
      ),
    );

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SessionBackgroundWorkMarker), findsOneWidget);
    expect(find.byType(SessionWorkingSpinner), findsNothing);
    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.session.historyBackgroundRunning), findsNothing);

    // Releasing the lease drops the marker back to the idle dot. The cubit
    // delivers the state change on a microtask, so give it a frame to land
    // before the selector rebuilds.
    leases.release(
      sessionId: _session.sessionId,
      memberId: 'm1',
      leaseId: 't1',
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(SessionBackgroundWorkMarker), findsNothing);
    expect(find.text(l10n.session.historyBackgroundRunning), findsNothing);
  });

  testWidgets('background lease does not name the task on the session row', (
    tester,
  ) async {
    final leases = SeatLeaseCubit(pruneInterval: null);
    final chatCubit = _RecordingChatCubit(seatLeaseCubit: leases);
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    addTearDown(leases.close);

    leases.acquireBackgroundTask(
      sessionId: _session.sessionId,
      memberId: 'm1',
      leaseId: 'acp-background-task',
      acquiredAt: DateTime.utc(2026, 10, 15),
      label: 'Run full client test suite',
    );

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(SessionBackgroundWorkMarker), findsOneWidget);
    expect(find.text('Run full client test suite'), findsNothing);
  });

  testWidgets('active mode archives on action tap', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chatCubit = _ArchiveRecordingChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.archive_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    await tester.tap(find.byIcon(Icons.archive_outlined));
    await tester.pump();

    expect(chatCubit.archivedSessionIds, ['sess-1']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('archive mode delete confirms before deleting', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final chatCubit = _ArchiveRecordingChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    final archived = _session.copyWith(archived: true, display: 'Old chat');

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        child: SidebarSessionTile(
          session: archived,
          archiveMode: true,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.unarchive_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.unarchive_outlined));
    await tester.pump();
    expect(chatCubit.unarchivedSessionIds, ['sess-1']);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(
      find.text(l10n.delete.conversationConfirm(name: 'Old chat')),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(chatCubit.deletedSessionIds, isEmpty);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.delete.delete));
    await tester.pumpAndSettle();
    expect(chatCubit.deletedSessionIds, ['sess-1']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'title Text follows ChatCubit SessionRowContent even if widget.session is stale',
    (tester) async {
      final chatCubit = testChatCubit(executableResolver: () => 'claude');
      final (attention, automationCubit) = _tileCubits();
      addTearDown(chatCubit.close);
      addTearDown(automationCubit.close);
      addTearDown(attention.close);

      final stale = AppSession(
        sessionId: 'sess-1',
        workspaceId: 'ws1',
        display: 'StaleTitle',
        createdAt: 1,
        updatedAt: 1,
      );
      chatCubit.applyState(
        chatCubit.state.copyWith(
          sessions: [stale.copyWith(display: 'LiveTitle')],
        ),
      );

      await tester.pumpWidget(
        _host(
          chatCubit: chatCubit,
          automationCubit: automationCubit,
          attentionCubit: attention,
          sessionRepository: SessionRepository(
            registry: AgentCatalog.instance,
            storage: testHomeStorage,
          ),
          child: SidebarSessionTile(session: stale, onTap: () {}),
        ),
      );
      await tester.pump();
      expect(find.text('LiveTitle'), findsOneWidget);
      expect(find.text('StaleTitle'), findsNothing);

      chatCubit.applyState(
        chatCubit.state.copyWith(
          sessions: [stale.copyWith(display: 'RenamedTitle')],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('RenamedTitle'), findsOneWidget);
      expect(find.text('LiveTitle'), findsNothing);
    },
  );

  testWidgets(
    'pin mark follows ChatCubit SessionRowContent even if widget.session is stale',
    (tester) async {
      final chatCubit = testChatCubit(executableResolver: () => 'claude');
      final (attention, automationCubit) = _tileCubits();
      addTearDown(chatCubit.close);
      addTearDown(automationCubit.close);
      addTearDown(attention.close);

      // The live session is pinned; the snapshot handed to the tile is not.
      chatCubit.applyState(
        chatCubit.state.copyWith(sessions: [_session.copyWith(pinned: true)]),
      );

      await tester.pumpWidget(
        _host(
          chatCubit: chatCubit,
          automationCubit: automationCubit,
          attentionCubit: attention,
          sessionRepository: SessionRepository(
            registry: AgentCatalog.instance,
            storage: testHomeStorage,
          ),
          child: SidebarSessionTile(session: _session, onTap: () {}),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.push_pin), findsOneWidget);

      chatCubit.applyState(
        chatCubit.state.copyWith(sessions: [_session.copyWith(pinned: false)]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byIcon(Icons.push_pin), findsNothing);
    },
  );

  testWidgets('unpinned session does not show trailing push_pin when idle', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    chatCubit.applyState(
      chatCubit.state.copyWith(sessions: [_session.copyWith(pinned: false)]),
    );

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.push_pin), findsNothing);
  });

  testWidgets('context menu includes scheduled message action', (tester) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.automations.sessionContextMenu), findsOneWidget);

    await _dismissContextMenu(tester);
  });

  testWidgets('context menu includes open session directory action', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.openSessionDirectory), findsOneWidget);

    await _dismissContextMenu(tester);
  });

  testWidgets('both session menus include the localized reference action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(l10n.referenceConversation, '引用会话');
    final contextReference = tester.widget<TpActionMenuPopupItem<String>>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TpActionMenuPopupItem<String> &&
            widget.value == 'reference',
      ),
    );
    expect(contextReference.label, l10n.referenceConversation);

    await _dismissContextMenu(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();

    expect(find.text(l10n.referenceConversation), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('both session menus include the localized open-to-side action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(l10n.session.openToSide, '在右侧分栏打开');
    final contextItem = tester.widget<TpActionMenuPopupItem<String>>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TpActionMenuPopupItem<String> &&
            widget.value == 'open_to_side',
      ),
    );
    expect(contextItem.label, l10n.session.openToSide);

    await _dismissContextMenu(tester);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(LightHoverRow)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();

    expect(find.text(l10n.session.openToSide), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('archive mode omits the open-to-side action', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        child: SidebarSessionTile(
          session: _session,
          archiveMode: true,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TpActionMenuPopupItem<String> &&
            widget.value == 'open_to_side',
      ),
      findsNothing,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('context menu shows manage item when session has automations', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    automationCubit.emit(
      AutomationState(
        automations: [_sessionAutomation()],
        status: AutomationLoadStatus.ready,
      ),
    );

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);

    final l10n = tester.element(find.byType(SidebarSessionTile)).l10n;
    expect(find.text(l10n.automations.sessionContextMenu), findsOneWidget);
    expect(
      find.text(l10n.automations.manageSessionContextMenu),
      findsOneWidget,
    );

    await _dismissContextMenu(tester);
  });

  testWidgets('context menu lists groups with membership checkmarks', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    final groupsCubit = await _groupsCubit(tester, [
      const SessionGroup(id: 'g1', name: '待办'),
      const SessionGroup(id: 'g2', name: 'Review', sessionIds: ['sess-1']),
    ]);
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    addTearDown(groupsCubit.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        groupsCubit: groupsCubit,
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    expect(find.text('待办'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    // sess-1 already belongs to g2 → exactly one checked group entry.
    expect(find.byIcon(Icons.check_box_outlined), findsOneWidget);
    await _dismissContextMenu(tester);
  });

  testWidgets('tapping a group item toggles membership', (tester) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    final groupsCubit = await _groupsCubit(tester, [
      const SessionGroup(id: 'g1', name: '待办'),
    ]);
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);
    addTearDown(groupsCubit.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        groupsCubit: groupsCubit,
      ),
    );
    await tester.pump();

    await _openContextMenu(tester);
    await tester.tap(find.text('待办'));
    await tester.pump();
    expect(
      groupsCubit.state.groupById('g1')!.containsSession('sess-1'),
      isTrue,
    );

    await _openContextMenu(tester);
    await tester.tap(find.text('待办'));
    await tester.pump();
    expect(
      groupsCubit.state.groupById('g1')!.containsSession('sess-1'),
      isFalse,
    );
  });

  testWidgets('no group provider → menu unchanged', (tester) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
      ),
    );
    await tester.pump();
    await _openContextMenu(tester);
    expect(find.byIcon(Icons.check_box_outlined), findsNothing);
    await _dismissContextMenu(tester);
  });

  testWidgets('waiting marker is visible and distinct from working spinner', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    chatCubit.updateWorkingSessionsForTest({_session.sessionId});
    attention.applyEvent(
      sessionId: _session.sessionId,
      memberId: 'seat-a',
      event: const AgentStatusEvent(state: AgentSeatAttention.waiting),
      skipPermissions: false,
    );

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );
    await tester.pump();

    expect(find.byKey(AppKeys.sidebarSessionWaitingMarker), findsOneWidget);
    expect(find.byType(SessionWorkingSpinner), findsNothing);
  });

  testWidgets('working spinner shows when session is working without waiting', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    chatCubit.updateWorkingSessionsForTest({_session.sessionId});

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );
    await tester.pump();

    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.byKey(AppKeys.sidebarSessionWaitingMarker), findsNothing);
  });

  testWidgets('launching pod (connecting) shows the sidebar working spinner', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    // Pod launching without any agent working yet — the sidebar must still
    // show the starting spinner (derived from pod phase, not busySessionIds).
    chatCubit
        .ensurePodRuntime(_session.sessionId)
        .setPhase(SessionPhase.connecting);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );
    await tester.pump();

    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
    expect(find.byKey(AppKeys.sidebarSessionWaitingMarker), findsNothing);
  });

  testWidgets('mounting the row seeds the runtime pod it shows', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(registry: AgentCatalog.instance, storage: testHomeStorage),
      ),
    );
    await tester.pump();

    expect(chatCubit.podRuntime(_session.sessionId), isNotNull);
  });

  testWidgets('pod phase arriving after mount flips the row indicator', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(registry: AgentCatalog.instance, storage: testHomeStorage),
      ),
    );
    await tester.pump();
    expect(find.byType(SessionWorkingSpinner), findsNothing);

    // Launched straight from the shell while the row sits mounted: the pod's
    // own notification must repaint the leading slot — no ChatCubit emit.
    chatCubit
        .ensurePodRuntime(_session.sessionId)
        .setPhase(SessionPhase.connecting);
    await tester.pump();

    expect(find.byType(SessionWorkingSpinner), findsOneWidget);
  });

  testWidgets('reorderable rows keep the title tooltip wrapper', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(registry: AgentCatalog.instance, storage: testHomeStorage),
        child: SidebarSessionTile(
          session: _session,
          index: 0,
          onTap: () {},
        ),
      ),
    );
    await tester.pump();

    // TpTooltip is OverlayPortal-based and unaffected by the TooltipVisibility
    // wrapper that suppresses the Material action-button tooltips here.
    expect(find.byType(TpTooltip), findsOneWidget);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: SessionRepository(registry: AgentCatalog.instance, storage: testHomeStorage),
        child: SidebarSessionTile(session: _session, onTap: () {}),
      ),
    );
    await tester.pump();

    expect(find.byType(TpTooltip), findsOneWidget);
  });

  testWidgets('tap while waiting selects first waiting seat, stays on Chat', (
    tester,
  ) async {
    final chatCubit = _RecordingChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    attention.applyEvent(
      sessionId: _session.sessionId,
      memberId: 'seat-waiting',
      event: const AgentStatusEvent(state: AgentSeatAttention.waiting),
      skipPermissions: false,
    );

    var activated = false;
    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
        onTap: () => activated = true,
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(SidebarSessionTile));
    await tester.pump();

    expect(activated, isTrue);
    expect(chatCubit.selectedMembers, ['seat-waiting']);
    // No forced Terminal switch — user answers AskUserQuestion cards in Chat.
    expect(chatCubit.workbenchViews, isEmpty);
  });

  testWidgets('cross-session waiting jump awaits open before seat select', (
    tester,
  ) async {
    final sessionB = AppSession(
      sessionId: 'sess-b',
      workspaceId: 'ws1',
      createdAt: 1,
      updatedAt: 1,
    );
    final chatCubit = _RecordingChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    // Session A is active; waiting is on B. The bar owns tab activation.
    final workbench = WorkbenchCubit();
    addTearDown(workbench.close);
    final bridge = WorkbenchChatBridge(workbench: workbench, chat: chatCubit);
    workbench.port = bridge;
    chatCubit.workbenchPort = bridge;
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: const ChatTabInfo(id: 'sess-a', title: 'A', subtitle: ''),
        cliTeamName: '',
        workspaceId: 'ws1',
      ),
    );
    chatCubit.tabStore.registerSession(
      ChatTab(
        info: ChatTabInfo(id: sessionB.sessionId, title: 'B', subtitle: ''),
        cliTeamName: '',
        workspaceId: 'ws1',
      ),
    );
    chatCubit.setActiveWorkspace('ws1');
    bridge.onSessionTabOpened('ws1', 'sess-a');
    bridge.onSessionTabOpened('ws1', sessionB.sessionId);
    workbench.activate('ws1', WorkbenchTabId.session('sess-a'));
    attention.applyEvent(
      sessionId: sessionB.sessionId,
      memberId: 'seat-b',
      event: const AgentStatusEvent(state: AgentSeatAttention.waiting),
      skipPermissions: false,
    );

    final openCompleter = Completer<void>();
    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
        child: SidebarSessionTile(
          session: sessionB,
          onTap: () async {
            chatCubit.eventOrder.add('activate-start');
            await openCompleter.future;
            workbench.activate(
              'ws1',
              WorkbenchTabId.session(sessionB.sessionId),
            );
            chatCubit.eventOrder.add('activate-done');
          },
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(SidebarSessionTile));
    await tester.pump();

    // Still opening B — must not selectMember on A yet.
    expect(chatCubit.selectedMembers, isEmpty);
    expect(chatCubit.workbenchViews, isEmpty);
    expect(chatCubit.activeTab?.info.id, 'sess-a');

    openCompleter.complete();
    await tester.pump();
    await tester.pump();

    expect(chatCubit.activeTab?.info.id, sessionB.sessionId);
    expect(chatCubit.activeSessionAtSelectMember, [sessionB.sessionId]);
    expect(chatCubit.selectedMembers, ['seat-b']);
    // Stays on Chat/History — no forced Terminal switch.
    expect(chatCubit.workbenchViews, isEmpty);
    expect(chatCubit.eventOrder, [
      'activate-start',
      'activate-done',
      'selectMember:seat-b',
    ]);
  });

  testWidgets('context menu offers Duplicate for simple sessions', (
    tester,
  ) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: '/nonexistent',
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );
    await _openContextMenu(tester);

    expect(find.text('Duplicate conversation'), findsOneWidget);
    final item = tester.widget<TpActionMenuPopupItem<String>>(
      find.byWidgetPredicate(
        (w) => w is TpActionMenuPopupItem<String> && w.value == 'duplicate',
      ),
    );
    expect(item.enabled, isTrue);
  });

  testWidgets('context menu hides Duplicate for team sessions', (tester) async {
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    final teamed = AppSession(
      sessionId: 'sess-team',
      workspaceId: 'ws1',
      sessionTeam: 'team-1',
      createdAt: 1,
    );
    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: '/nonexistent',
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
        child: SidebarSessionTile(session: teamed, onTap: () {}),
      ),
    );
    await _openContextMenu(tester);

    expect(find.text('Duplicate conversation'), findsNothing);
  });

  testWidgets('tapping Duplicate calls the cubit and opens the fork', (
    tester,
  ) async {
    final recorded = <String>[];
    final chatCubit = _DuplicateRecordingChatCubit(recorded);
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: '/nonexistent',
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );
    await _openContextMenu(tester);
    await tester.tap(find.text('Duplicate conversation'));
    await tester.pumpAndSettle();

    expect(recorded.single, 'sess-1');

    // Dismiss the success toast so its auto-close timer does not outlive
    // the widget tree (same pattern as app_toast_recorder_test.dart).
    TpToast.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets('duplicate item is disabled while a duplicate is in flight', (
    tester,
  ) async {
    final chatCubit = _GatedDuplicateChatCubit();
    final (attention, automationCubit) = _tileCubits();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        sessionRepository: SessionRepository(
          registry: AgentCatalog.instance,
          rootDir: '/nonexistent',
          storage: testHomeStorage,
        ),
        attentionCubit: attention,
      ),
    );

    await _openContextMenu(tester);
    await tester.tap(find.text('Duplicate conversation'));
    await tester.pump();
    expect(chatCubit.calls, 1);

    // Re-open the context menu while the first duplicate still awaits.
    await _openContextMenu(tester);
    final duplicateItem = tester.widget<TpActionMenuPopupItem<String>>(
      find.byWidgetPredicate(
        (w) => w is TpActionMenuPopupItem<String> && w.value == 'duplicate',
      ),
    );
    expect(duplicateItem.enabled, isFalse);
    await _dismissContextMenu(tester);

    chatCubit.gate.complete();
    await tester.pumpAndSettle();
    // Exactly one round-trip ran; nothing re-entered while in flight.
    expect(chatCubit.calls, 1);

    TpToast.dismiss();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  });

  testWidgets('rename from the hover overflow menu applies the new title', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final session = _session.copyWith(display: 'old-title');
    final chatCubit = testChatCubit(executableResolver: () => 'claude');
    chatCubit.emit(chatCubit.state.copyWith(sessions: [session]));
    final (attention, automationCubit) = _tileCubits();
    final repo = _RenameRecordingRepo();
    addTearDown(chatCubit.close);
    addTearDown(automationCubit.close);
    addTearDown(attention.close);

    await tester.pumpWidget(
      _host(
        chatCubit: chatCubit,
        automationCubit: automationCubit,
        attentionCubit: attention,
        sessionRepository: repo,
        child: SidebarSessionTile(session: session, onTap: () {}),
      ),
    );
    await tester.pump();

    await _openHoverOverflowMenu(tester);
    await tester.tap(find.text('Rename conversation'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'new-title');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repo.renamed['sess-1'], 'new-title');
    expect(chatCubit.state.sessions.single.display, 'new-title');
    expect(find.text('new-title'), findsWidgets);
    debugDefaultTargetPlatformOverride = null;
  });
}
