import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/launch/connect/member_connector.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/runtime/tab_member_coordination_factory.dart';
import 'package:teampilot/services/chat/launch/session/member_input_ready_wait.dart';
import 'package:teampilot/services/chat/launch/session/tab_member_materializer.dart';
import 'package:teampilot/services/chat/runtime/pty/tab_member_pty_delivery.dart';
import 'package:teampilot/services/chat/runtime/tab_session_runtime_coordinator.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';
import 'package:teampilot/services/chat/runtime/pty/fullscreen_pty_automation.dart';
import 'package:teampilot/services/chat/runtime/pty/member_pty_inject_service.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_store.dart';
import 'package:teampilot/services/terminal/terminal_session.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../integration/support/connected_recording_shell.dart';
import '../../support/post_frame_test_harness.dart';
import '../../support/rust_lib_test_init.dart';

class _NoopConnector implements MemberConnector {
  @override
  void scheduleMemberConnect(
    TeamProfile team,
    TeamMemberConfig member,
    String sessionId, {
    bool selectMember = true,
  }) {}
}

const _sessionId = 'sess-codex';
const _memberId = 'sess-codex';

Future<String> _waitForWindow(
  TerminalSession session,
  bool Function(String window) match, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  var last = '';
  while (DateTime.now().isBefore(deadline)) {
    await session.probe.syncDisplayGrid();
    last = session.probe.describeProbeWindow(scanRows: 52);
    if (match(last)) return last;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return last;
}

void main() {
  setUpAll(initRustLibForTests);
  setUp(setUpTestAppStorage);
  tearDown(tearDownTestAppStorage);

  test('Codex splash is not a composer surface after boot frame', () async {
    final harness = await _ComposerHarness.connect(cli: const AgentId('codex'));
    addTearDown(harness.dispose);

    await harness.paintTrustScreen();
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
    );
  });

  test('Codex composer chrome is not ready until dwell elapses', () async {
    final harness = await _ComposerHarness.connect(cli: const AgentId('codex'));
    addTearDown(harness.dispose);

    await harness.paintComposer();
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Codex resume history streaming keeps composer unready', () async {
    final harness = await _ComposerHarness.connect(cli: const AgentId('codex'));
    addTearDown(harness.dispose);

    await harness.paintComposer();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await harness.paintHistory('user: 提交吧');
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
      reason: 'streaming resume history must restart composer dwell',
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Cursor composer chrome is not ready until dwell elapses', () async {
    final harness = await _ComposerHarness.connect(
      cli: const AgentId('cursor'),
    );
    addTearDown(harness.dispose);

    await harness.paintCursorComposer();
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Cursor full-screen flicker keeps composer unready', () async {
    final harness = await _ComposerHarness.connect(
      cli: const AgentId('cursor'),
    );
    addTearDown(harness.dispose);

    await harness.paintCursorComposer();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await harness.paintFlickerFrame('thinking');
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
      reason: 'startup redraws must restart Cursor composer dwell',
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Opencode composer chrome is not ready until dwell elapses', () async {
    final harness = await _ComposerHarness.connect(
      cli: const AgentId('opencode'),
    );
    addTearDown(harness.dispose);

    await harness.paintOpencodeComposer();
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Opencode MCP connect repaint keeps composer unready', () async {
    final harness = await _ComposerHarness.connect(
      cli: const AgentId('opencode'),
    );
    addTearDown(harness.dispose);

    await harness.paintOpencodeComposer();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    // MCP server finishes connecting -> status bar repaints (⊙ 2 MCP).
    await harness.paintFlickerFrame('~/git/hhoa/huji:main  \u2299 2 MCP');
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isFalse,
      reason: 'MCP connect repaint must restart Opencode composer dwell',
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Claude boot frame is enough without composer chrome', () async {
    final harness = await _ComposerHarness.connect(
      cli: const AgentId('claude'),
    );
    addTearDown(harness.dispose);

    await harness.paintTrustScreen();
    expect(
      harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
      isTrue,
    );
  });

  test('Codex doorbell defers on splash even after boot frame', () async {
    final harness = await _ComposerHarness.connect(cli: const AgentId('codex'));
    addTearDown(harness.dispose);

    await harness.paintTrustScreen();
    await harness.delivery
        .deliverMemberStdin(
          _sessionId,
          _memberId,
          TeamBus.doorbellNotice,
          automation: true,
          latchUserTurn: false,
        )
        .timeout(const Duration(seconds: 2));

    expect(
      harness.shell.ptyInputJoined.contains(TeamBus.doorbellNotice),
      isFalse,
    );
    expect(harness.shell.ptyInputJoined.contains('\r'), isTrue);
  });

  test(
    'Codex deferred doorbell re-pastes on retry after composer is ready',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
        automation: FullscreenPtyAutomation(
          timing: PtyAutomationTiming.instant(),
        ),
      );
      addTearDown(harness.dispose);

      await harness.paintTrustScreen();
      await harness.delivery
          .deliverMemberStdin(
            _sessionId,
            _memberId,
            TeamBus.doorbellNotice,
            automation: true,
            latchUserTurn: false,
          )
          .timeout(const Duration(seconds: 2));
      expect(
        harness.shell.ptyInputJoined.contains(TeamBus.doorbellNotice),
        isFalse,
        reason: 'splash must not receive the doorbell paste',
      );

      await harness.paintComposer();
      expect(
        harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
        isFalse,
        reason: 'first observe starts Codex composer dwell',
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(
        harness.delivery.isMemberComposerSurfaceReady(_sessionId, _memberId),
        isTrue,
      );

      await harness.delivery
          .retryMemberDelivery(_sessionId, _memberId, TeamBus.doorbellNotice)
          .timeout(const Duration(seconds: 5));

      expect(
        harness.shell.ptyInputJoined.contains(TeamBus.doorbellNotice),
        isTrue,
        reason:
            'retry after surface-ready must paste; CR-only leaves mail '
            'undelivered forever (mixed team mute)',
      );
    },
  );

  test(
    'ensureMemberInputReady waits for Codex composer then proceeds',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
      );
      addTearDown(harness.dispose);
      await harness.paintTrustScreen();

      var completed = false;
      final pending = harness.materializer
          .ensureMemberInputReady(_sessionId, _memberId, directToPty: true)
          .then((_) => completed = true);

      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(completed, isFalse);
      expect(harness.shell.ptyInputJoined.contains('\r'), isTrue);

      await harness.paintComposer();
      await pending.timeout(const Duration(seconds: 2));
      expect(completed, isTrue);
    },
  );

  test(
    'ensureMemberInputReady times out on short cap without composer',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
      );
      addTearDown(harness.dispose);

      final started = DateTime.now();
      await expectLater(
        harness.materializer.ensureMemberInputReady(
          _sessionId,
          _memberId,
          directToPty: true,
          waitCap: const Duration(milliseconds: 250),
        ),
        throwsA(
          isA<MemberInputReadyException>().having(
            (e) => e.failure,
            'failure',
            MemberInputReadyFailure.timedOut,
          ),
        ),
      );
      expect(
        DateTime.now().difference(started) < const Duration(seconds: 5),
        isTrue,
        reason: 'cap must not fall back to a 120s wall clock',
      );
    },
  );

  test('ensureMemberInputReady aborts when the shell dies', () async {
    final harness = await _ComposerHarness.connect(cli: const AgentId('codex'));
    addTearDown(harness.dispose);

    final pending = harness.materializer.ensureMemberInputReady(
      _sessionId,
      _memberId,
      directToPty: true,
      waitCap: const Duration(seconds: 10),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    harness.shell.session.failLaunch('test kill');

    await expectLater(
      pending,
      throwsA(
        isA<MemberInputReadyException>().having(
          (e) => e.failure,
          'failure',
          MemberInputReadyFailure.dead,
        ),
      ),
    );
  });

  test(
    'ensureMemberInputReady exits promptly when the operator stop flips',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
      );
      addTearDown(harness.dispose);
      await harness.paintTrustScreen();

      var stopped = false;
      final pending = harness.materializer.ensureMemberInputReady(
        _sessionId,
        _memberId,
        directToPty: true,
        waitCap: const Duration(seconds: 30),
        aborted: () => stopped,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      stopped = true;

      // Returns normally — the caller's cancelled check drops the prompt.
      await pending.timeout(const Duration(seconds: 2));
    },
  );

  test(
    'ensureMemberInputReady exits promptly when stop interrupts connect wait',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
      );
      addTearDown(harness.dispose);
      harness.shell.session.disconnect();

      var stopped = false;
      final pending = harness.materializer.ensureMemberInputReady(
        _sessionId,
        _memberId,
        directToPty: true,
        waitCap: const Duration(seconds: 30),
        aborted: () => stopped,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      stopped = true;

      await pending.timeout(const Duration(seconds: 2));
    },
  );

  test(
    'ensureMemberInputReady returns before materialize when already stopped',
    () async {
      final harness = await _ComposerHarness.connect(
        cli: const AgentId('codex'),
      );
      addTearDown(harness.dispose);

      await harness.materializer.ensureMemberInputReady(
        _sessionId,
        _memberId,
        directToPty: true,
        aborted: () => true,
      );

      expect(
        harness.shell.ptyInputJoined,
        isEmpty,
        reason: 'a stopped send must not nudge the boot gate',
      );
    },
  );
}

final class _ComposerHarness {
  _ComposerHarness({
    required this.store,
    required this.shell,
    required this.delivery,
    required this.ptyInject,
    required this.materializer,
  });

  final ChatTabStore store;
  final ConnectedRecordingShell shell;
  final TabMemberPtyDelivery delivery;
  final MemberPtyInjectService ptyInject;
  final TabMemberMaterializer materializer;

  static Future<_ComposerHarness> connect({
    required AgentId cli,
    MemberPtyInjectService? ptyInject,
    FullscreenPtyAutomation? automation,
  }) async {
    final store = ChatTabStore(storage: testHomeStorage);
    store.setActiveWorkspaceId('ws-1');
    final tab =
        ChatTab(
            info: const ChatTabInfo(id: _sessionId, title: 't', subtitle: ''),
            workspaceId: 'ws-1',
            cliTeamName: '',
          )
          ..persistedSession = AppSession(
            sessionId: _sessionId,
            workspaceId: 'ws-1',
            sessionTeam: '',
            cli: cli,
            createdAt: 0,
          );
    store.registerSession(tab);

    final shell = await ConnectedRecordingShell.connect();
    tab.attachShell(_memberId, shell.session);
    shell.session.activityTracker.latchBootFrameReadyForTest(
      DateTime.now().subtract(const Duration(seconds: 5)),
    );

    final auto = automation ?? FullscreenPtyAutomation();
    final inject = ptyInject ?? MemberPtyInjectService(automation: auto);
    final delivery = TabMemberPtyDelivery(
      tabStore: store,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: store,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      ptyInject: inject,
      promptDeliveries: PromptDeliveryCoordinator(
        store: MemoryPromptDeliveryStore(),
        commands: TabPromptDeliveryCommands(
          executionCapabilities: AgentCatalog.instance.executionCapabilities,
          store,
          automation: auto,
        ),
      ),
    );
    final runtime = TabSessionRuntimeCoordinator(
      tabStore: store,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'true',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      delivery: delivery,
    );
    final materializer = TabMemberMaterializer(
      runtime: runtime,
      tabStore: store,
      connector: _NoopConnector(),
      activeTeam: () => null,
      isClosed: () => false,
      isMixedBusRegistered: (_) => false,
      isMemberConnectOwnedElsewhere: (_, _) => false,
    );
    return _ComposerHarness(
      store: store,
      shell: shell,
      delivery: delivery,
      ptyInject: inject,
      materializer: materializer,
    );
  }

  Future<void> paintTrustScreen() async {
    await shell.emitPtyOutput(
      'Do you trust this directory?\r\nPress enter\r\n',
    );
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains('trust') || text.contains('Press enter'),
    );
    expect(
      window.contains('trust') || window.contains('Press enter'),
      isTrue,
      reason: 'trust screen should land on the probe grid\n$window',
    );
  }

  Future<void> paintCursorComposer() async {
    await shell.emitPtyOutput('→ Plan, search\r\n');
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains('→'),
    );
    expect(
      window.contains('→'),
      isTrue,
      reason: 'Cursor composer chrome should land on the probe grid\n$window',
    );
  }

  Future<void> paintOpencodeComposer() async {
    await shell.emitPtyOutput('\u2503  Ask anything...\r\n\u2503\r\n');
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains('\u2503'),
    );
    expect(
      window.contains('\u2503'),
      isTrue,
      reason: 'Opencode composer chrome should land on the probe grid\n$window',
    );
  }

  Future<void> paintFlickerFrame(String line) async {
    await shell.emitPtyOutput('$line\r\n');
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains(line),
    );
    expect(
      window.contains(line),
      isTrue,
      reason: 'flicker frame should land on the probe grid\n$window',
    );
  }

  Future<void> paintComposer() async {
    await shell.emitPtyOutput('gpt-5.6-luna default · /tmp\r\n› \r\n');
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains('default ·') || text.contains('›'),
    );
    expect(
      window.contains('default ·') || window.contains('›'),
      isTrue,
      reason: 'composer chrome should land on the probe grid\n$window',
    );
  }

  Future<void> paintHistory(String line) async {
    await shell.emitPtyOutput('$line\r\n');
    final window = await _waitForWindow(
      shell.session,
      (text) => text.contains(line),
    );
    expect(
      window.contains(line),
      isTrue,
      reason: 'history line should land on the probe grid\n$window',
    );
  }

  Future<void> dispose() => shell.dispose();
}
