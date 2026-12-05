import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/cubits/session/acp/acp_chat_runtime_cubit.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/session/session_workbench_view.dart';
import 'package:teampilot/services/chat/runtime/tab_member_reclaim_watch.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/team_bus/agent_node.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_reclaim_policy.dart';
import 'package:teampilot/services/acp/acp_client_extensions.dart';
import 'package:teampilot/services/acp/acp_session.dart';
import 'package:teampilot/services/acp/acp_session_runtime.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../../support/fake_terminal_session.dart';
import '../../support/in_memory_filesystem.dart';
import '../../services/chat/team_bus/support/fake_member_launcher.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart'
    show AgentProtocol;

const _lead = TeamMemberConfig(id: 'team-lead', name: 'lead');
const _worker = TeamMemberConfig(id: 'worker-1', name: 'worker');
const _team = TeamProfile(
  id: 't',
  name: 'T',
  teamMode: TeamMode.mixed,
  members: [_lead, _worker],
);

ChatTab _tabWithBus({String id = 'sess'}) {
  final tab = ChatTab(
    info: ChatTabInfo(id: id, title: 't', subtitle: 's'),
    cliTeamName: 'ct',
  );
  tab.workbenchView = SessionWorkbenchView.chat; // nothing displayed
  return tab;
}

/// Simple (unteamed) session tab: one shell keyed by session id, selected.
ChatTab _simpleTab({required SessionWorkbenchView view}) {
  final tab = ChatTab(
    info: ChatTabInfo(id: 'sess', title: 't', subtitle: 's'),
    cliTeamName: 'ct',
  );
  tab.persistedSession = AppSession(
    sessionId: 'sess',
    workspaceId: 'ws',
    createdAt: 1,
    sessionTeam: '',
  );
  tab.selectedMemberId = 'sess';
  tab.workbenchView = view;
  return tab;
}

/// Personal terminal-less ACP session tab: runtime aliased into
/// [ChatTab.acpRuntimes] under the session id.
ChatTab _personalAcpTab({String id = 'sess', bool pinned = false}) {
  final tab = ChatTab(
    info: ChatTabInfo(id: id, title: 't', subtitle: 's'),
    cliTeamName: 'ct',
  );
  tab.persistedSession = AppSession(
    sessionId: id,
    workspaceId: 'ws',
    createdAt: 1,
    sessionTeam: '',
    protocol: AgentProtocol.acp,
    pinned: pinned,
  );
  tab.workbenchView = SessionWorkbenchView.chat;
  return tab;
}

TeamBus _busWith(
  String memberId,
  MemberLifecycle lifecycle,
  MemberActivity activity,
) {
  final bus = TeamBus(launcher: FakeMemberLauncher());
  bus.declareMember(
    AgentNode.test(
      memberId: memberId,
      lifecycle: lifecycle,
      activity: activity,
    ),
  );
  return bus;
}

TabMemberReclaimWatch _watch(
  ChatTabStore store, {
  required void Function(String, String) onDiscard,
  required DateTime Function() now,
  bool Function(String sessionId)? isSessionPinned,
  bool Function(String sessionId)? sessionBusyFromDeliveryInFlight,
  bool Function(String sessionId)? sessionBusyFromAttention,
  bool Function(String sessionId, String memberId)? seatHasActiveLeases,
  TeamProfile? Function()? team,
  TerminalReclaimPolicy? acpPolicy,
  void Function(String, String)? onDiscardAcpSeat,
  String? Function()? activeSessionId,
  void Function(String)? onDiscardPersonalAcp,
}) => TabMemberReclaimWatch(
  tabStore: store,
  reclaimEnabled: () => true,
  activeTeam: team ?? (() => _team),
  policy: () => const TerminalReclaimPolicy(idleAfter: Duration(seconds: 2)),
  onDiscardMember: onDiscard,
  isSessionPinned: isSessionPinned,
  sessionBusyFromDeliveryInFlight: sessionBusyFromDeliveryInFlight,
  sessionBusyFromAttention: sessionBusyFromAttention,
  seatHasActiveLeases: seatHasActiveLeases,
  now: now,
  acpPolicy: () =>
      acpPolicy ?? const TerminalReclaimPolicy(idleAfter: Duration(seconds: 2)),
  onDiscardAcpSeat: onDiscardAcpSeat,
  activeSessionId: activeSessionId,
  onDiscardPersonalAcp: onDiscardPersonalAcp,
);

/// Minimal all-stub [AcpSessionRuntimeApi] so the reclaim watch tests can build
/// an [AcpChatRuntimeCubit] in a known phase.
class _FakeAcpRuntime implements AcpSessionRuntimeApi {
  final updatesController = StreamController<AcpSessionUpdate>.broadcast();
  final permissionsController =
      StreamController<AgentPermissionRequest>.broadcast();
  final clientRequestsController =
      StreamController<AcpPendingClientRequest>.broadcast();

  bool started = false;
  bool closed = false;

  @override
  Future<void> start({
    required AgentId tool,
    required String executable,
    required String sessionToolDir,
    required String workingDirectory,
    Map<String, String> baseEnv = const {},
    List<acpd.McpServer> mcpServers = const [],
    LaunchSecurityPolicy permissionPolicy = LaunchSecurityPolicy.fullAccess,
    String? resumeSessionId,
    List<String> additionalDirectories = const [],
  }) async {
    started = true;
  }

  @override
  void setPermissionPolicy(LaunchSecurityPolicy policy) {}

  @override
  bool get isStarted => started;

  @override
  String get sessionId => 'acp-session-1';

  @override
  Future<void> prompt(String text) async {}

  @override
  Stream<AcpSessionUpdate> get updates => updatesController.stream;

  @override
  Stream<AgentPermissionRequest> get permissionRequests =>
      permissionsController.stream;

  @override
  Stream<AcpPendingClientRequest> get clientRequests =>
      clientRequestsController.stream;

  @override
  AcpAuthNotice? get lastAuthNotice => null;

  @override
  Future<int>? get agentProcessExitCode => null;

  @override
  Future<AgentPermissionReplyKind?> answerPermission(
    AgentPermissionReplyKind reply, {
    AgentPermissionAlwaysOption? always,
  }) async => reply;

  @override
  Future<void> answerAsk(AcpAskHoldReply reply) async {}

  @override
  Future<void> answerPlan(AcpPlanHoldReply reply) async {}

  @override
  void cancel() {}

  @override
  Future<void> close() async {
    closed = true;
  }
}

Future<AcpChatRuntimeCubit> _readyCubit() async {
  final cubit = AcpChatRuntimeCubit(
    runtime: _FakeAcpRuntime(),
    sessionId: 'sess',
    tool: const AgentId('gemini'),
  );
  await cubit.start(
    executable: 'gemini',
    sessionToolDir: '/tmp/tool',
    workingDirectory: '/w',
  );
  return cubit;
}

AcpChatRuntimeCubit _launchingCubit() => AcpChatRuntimeCubit(
  runtime: _FakeAcpRuntime(),
  sessionId: 'sess',
  tool: const AgentId('gemini'),
);

Future<AcpChatRuntimeCubit> _endedCubit() async {
  final cubit = await _readyCubit();
  cubit.handleProcessExited(1);
  return cubit;
}

void main() {
  test('reclaims an idle worker after threshold, never the lead', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    store.registerSession(tab);
    final bus = _busWith(
      'team-lead',
      MemberLifecycle.running,
      MemberActivity.turnDoneReady,
    );
    bus.declareMember(
      AgentNode.test(
        memberId: 'worker-1',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneBusWait, // parked, idle
      ),
    );
    tab.teamBus = bus;
    tab.attachShell('team-lead', _runningShell());
    tab.attachShell('worker-1', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
    );

    watch.tick(); // seeds idleSince
    expect(discarded, isEmpty);
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, contains(('sess', 'worker-1')));
    expect(discarded, isNot(contains(('sess', 'team-lead'))));
  });

  test('in-turn and unread members are never reclaimed', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    store.registerSession(tab);
    final bus = _busWith(
      'worker-1',
      MemberLifecycle.running,
      MemberActivity.active,
    );
    tab.teamBus = bus;
    tab.attachShell('worker-1', _runningShell());
    // Seed an unread so hasUnread also guards.
    bus.deliverUserCommand('worker-1', 'hello');

    final discarded = <(String, String)>[];
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => DateTime(2026, 8, 9, 12, 0, 0),
    );

    watch.tick();
    expect(discarded, isEmpty, reason: 'in-turn member is protected');
  });

  test('pinned sessions are never reclaimed', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    store.registerSession(tab);
    final bus = _busWith(
      'worker-1',
      MemberLifecycle.running,
      MemberActivity.turnDoneBusWait,
    );
    tab.teamBus = bus;
    tab.attachShell('worker-1', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
      isSessionPinned: (id) => id == 'sess',
    );

    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty, reason: 'pinned session terminals stay live');
  });

  test('persistedSession.pinned protects without callback', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    tab.persistedSession = AppSession(
      sessionId: 'sess',
      workspaceId: 'ws',
      createdAt: 1,
      pinned: true,
      sessionTeam: 't',
    );
    store.registerSession(tab);
    final bus = _busWith(
      'worker-1',
      MemberLifecycle.running,
      MemberActivity.turnDoneBusWait,
    );
    tab.teamBus = bus;
    tab.attachShell('worker-1', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
    );

    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty);
  });

  test('delivery in-flight protects an idle worker from reclaim', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    store.registerSession(tab);
    final bus = _busWith(
      'team-lead',
      MemberLifecycle.running,
      MemberActivity.turnDoneReady,
    );
    bus.declareMember(
      AgentNode.test(
        memberId: 'worker-1',
        lifecycle: MemberLifecycle.running,
        activity: MemberActivity.turnDoneBusWait,
      ),
    );
    tab.teamBus = bus;
    tab.attachShell('team-lead', _runningShell());
    tab.attachShell('worker-1', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
      sessionBusyFromDeliveryInFlight: (id) => id == 'sess',
    );

    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty);
  });

  test('simple session terminal shown in terminal view is never reclaimed', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _simpleTab(view: SessionWorkbenchView.terminal);
    store.registerSession(tab);
    tab.attachShell('sess', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
      team: () => null,
    );

    watch.tick(); // seeds idleSince
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty, reason: 'the displayed terminal stays live');
  });

  test('simple session terminal hidden behind chat view is reclaimed', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _simpleTab(view: SessionWorkbenchView.chat);
    store.registerSession(tab);
    tab.attachShell('sess', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
      team: () => null,
    );

    watch.tick(); // seeds idleSince
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, contains(('sess', 'sess')));
  });

  test('a member with a live seat lease is never discarded', () {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _simpleTab(view: SessionWorkbenchView.chat);
    store.registerSession(tab);
    tab.attachShell('sess', _runningShell());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    var leased = true;
    final watch = _watch(
      store,
      onDiscard: (s, m) => discarded.add((s, m)),
      now: () => now,
      seatHasActiveLeases: (sessionId, memberId) =>
          sessionId == 'sess' && memberId == 'sess' && leased,
      team: () => null,
    );

    watch.tick(); // seeds idleSince
    now = now.add(const Duration(seconds: 3));
    watch.tick();
    expect(discarded, isEmpty, reason: 'seat lease holds the terminal');

    // Flip the lease off (task notification arrived) — the same idle
    // member becomes reclaimable, proving the lease arm held it back.
    leased = false;
    watch.tick(); // re-seeds idleSince for the now-unprotected member
    now = now.add(const Duration(seconds: 3));
    watch.tick();
    expect(discarded, contains(('sess', 'sess')));
  });

  test('reclaims an idle hidden ACP seat', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    tab.persistedSession = AppSession(
      sessionId: 'sess',
      workspaceId: 'ws',
      createdAt: 1,
      sessionTeam: 't',
    );
    store.registerSession(tab);
    final bus = _busWith(
      'worker-1',
      MemberLifecycle.running,
      MemberActivity.turnDoneBusWait,
    );
    tab.teamBus = bus;
    tab.attachAcp('worker-1', await _readyCubit());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (_, __) {},
      now: () => now,
      onDiscardAcpSeat: (s, m) => discarded.add((s, m)),
    );
    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();
    expect(discarded, contains(('sess', 'worker-1')));
  });

  test(
    'reclaims a hidden personal ACP runtime, never the selected/launching seat',
    () async {
      final store = ChatTabStore(storage: fakeHomeStorage());

      // Selected seat: protected via isDisplayed.
      final selected = _tabWithBus(id: 'sess-selected');
      selected.persistedSession = AppSession(
        sessionId: 'sess-selected',
        workspaceId: 'ws',
        createdAt: 1,
        sessionTeam: 't',
      );
      selected.selectedMemberId = 'worker-1';
      store.registerSession(selected);
      selected.teamBus = _busWith(
        'worker-1',
        MemberLifecycle.running,
        MemberActivity.turnDoneBusWait,
      );
      selected.attachAcp('worker-1', await _readyCubit());

      // Personal ACP tab: visibility is tab-level (centre-active). Hidden here,
      // so it is reclaimed.
      final personal = _personalAcpTab(id: 'sess-personal');
      store.registerSession(personal);
      personal.acpRuntime = await _readyCubit();

      // Launching seat: protected via shellConnecting.
      final launching = _tabWithBus(id: 'sess-launching');
      launching.persistedSession = AppSession(
        sessionId: 'sess-launching',
        workspaceId: 'ws',
        createdAt: 1,
        sessionTeam: 't',
      );
      store.registerSession(launching);
      launching.attachAcp('worker-1', _launchingCubit());

      final acpDiscarded = <(String, String)>[];
      final personalDiscarded = <String>[];
      var now = DateTime(2026, 8, 9, 12, 0, 0);
      final watch = _watch(
        store,
        onDiscard: (_, __) {},
        now: () => now,
        activeSessionId: () => 'sess-selected',
        onDiscardAcpSeat: (s, m) => acpDiscarded.add((s, m)),
        onDiscardPersonalAcp: personalDiscarded.add,
      );
      watch.tick();
      now = now.add(const Duration(seconds: 3));
      watch.tick();

      expect(acpDiscarded, isEmpty);
      expect(personalDiscarded, ['sess-personal']);
    },
  );

  test('never reclaims a centre-active personal ACP runtime', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _personalAcpTab();
    store.registerSession(tab);
    tab.acpRuntime = await _readyCubit();

    final discarded = <String>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (_, __) {},
      now: () => now,
      activeSessionId: () => 'sess',
      onDiscardPersonalAcp: discarded.add,
    );
    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty, reason: 'the operator is looking at it');
  });

  test(
    'a live seat lease or in-flight delivery protects personal ACP',
    () async {
      final store = ChatTabStore(storage: fakeHomeStorage());
      final tab = _personalAcpTab();
      store.registerSession(tab);
      tab.acpRuntime = await _readyCubit();

      final discarded = <String>[];
      var now = DateTime(2026, 8, 9, 12, 0, 0);
      var leased = true;
      var delivering = false;
      final watch = _watch(
        store,
        onDiscard: (_, __) {},
        now: () => now,
        activeSessionId: () => 'other',
        seatHasActiveLeases: (sessionId, memberId) =>
            sessionId == 'sess' && memberId == 'acp' && leased,
        sessionBusyFromDeliveryInFlight: (id) => delivering && id == 'sess',
        onDiscardPersonalAcp: discarded.add,
      );
      watch.tick();
      now = now.add(const Duration(seconds: 3));
      watch.tick();
      expect(discarded, isEmpty, reason: 'seat lease holds the runtime');

      // In-flight delivery also holds it.
      leased = false;
      delivering = true;
      watch.tick();
      now = now.add(const Duration(seconds: 3));
      watch.tick();
      expect(
        discarded,
        isEmpty,
        reason: 'delivery in flight holds the runtime',
      );

      // Nothing holds it now.
      delivering = false;
      watch.tick();
      now = now.add(const Duration(seconds: 3));
      watch.tick();
      expect(discarded, ['sess']);
    },
  );

  test('a pinned personal ACP session is never reclaimed', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _personalAcpTab(pinned: true);
    store.registerSession(tab);
    tab.acpRuntime = await _readyCubit();

    final discarded = <String>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (_, __) {},
      now: () => now,
      activeSessionId: () => 'other',
      onDiscardPersonalAcp: discarded.add,
    );
    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();

    expect(discarded, isEmpty);
  });

  test('a null acpPolicy skips the ACP pass (backward compat)', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    tab.persistedSession = AppSession(
      sessionId: 'sess',
      workspaceId: 'ws',
      createdAt: 1,
      sessionTeam: 't',
    );
    store.registerSession(tab);
    tab.attachAcp('worker-1', await _readyCubit());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = TabMemberReclaimWatch(
      tabStore: store,
      reclaimEnabled: () => true,
      activeTeam: () => _team,
      policy: () =>
          const TerminalReclaimPolicy(idleAfter: Duration(seconds: 2)),
      onDiscardMember: (_, __) {},
      now: () => now,
      acpPolicy: null,
      onDiscardAcpSeat: (s, m) => discarded.add((s, m)),
    );
    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();
    expect(discarded, isEmpty);
  });

  test('never reclaims an ACP seat in ended phase', () async {
    final store = ChatTabStore(storage: fakeHomeStorage());
    final tab = _tabWithBus();
    tab.persistedSession = AppSession(
      sessionId: 'sess',
      workspaceId: 'ws',
      createdAt: 1,
      sessionTeam: 't',
    );
    store.registerSession(tab);
    tab.attachAcp('worker-1', await _endedCubit());

    final discarded = <(String, String)>[];
    var now = DateTime(2026, 8, 9, 12, 0, 0);
    final watch = _watch(
      store,
      onDiscard: (_, __) {},
      now: () => now,
      onDiscardAcpSeat: (s, m) => discarded.add((s, m)),
    );
    watch.tick();
    now = now.add(const Duration(seconds: 3));
    watch.tick();
    expect(discarded, isEmpty);
  });
}

FakeTerminalSession _runningShell() {
  final shell = FakeTerminalSession(
    executable: 'claude',
    fs: InMemoryFilesystem(),
  );
  shell.connect(workingDirectory: '/work');
  return shell;
}
