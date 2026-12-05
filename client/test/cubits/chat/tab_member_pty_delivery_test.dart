import 'package:teampilot/services/host/agent_catalog.dart';
import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    as contracts;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/agent_runtime/production_tui_session_runtime.dart';
import 'package:teampilot/services/chat/launch/connect/chat_session_shell_factory.dart';
import 'package:teampilot/services/chat/session/chat_tab_store.dart';
import 'package:teampilot/services/chat/session/chat_tab.dart';
import 'package:teampilot/services/chat/session/chat_tab_info.dart';
import 'package:teampilot/services/chat/runtime/tab_member_coordination_factory.dart';
import 'package:teampilot/services/chat/runtime/pty/tab_member_pty_delivery.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_coordinator.dart';
import 'package:teampilot/services/chat/conversation/prompt_delivery/prompt_delivery_store.dart';
import 'package:teampilot/services/chat/runtime/pty/fullscreen_pty_automation.dart';
import 'package:teampilot/services/chat/runtime/pty/terminal_input_command_queue.dart';
import 'package:teampilot/services/chat/team_bus/team_bus.dart';

import '../../integration/support/connected_recording_shell.dart';
import '../../support/rust_lib_test_init.dart';
import '../../support/in_memory_filesystem.dart';

void main() {
  setUpAll(initRustLibForTests);

  test(
    'package TUI direct send bypasses legacy automation and latches once',
    () async {
      final runtime = _FakePackageTuiRuntime();
      final afterTurn = <String>[];
      final harness = _DeliveryHarness.package(
        runtime: runtime,
        onAfterTurnLatched: (sessionId, memberId) {
          afterTurn.add('$sessionId:$memberId');
        },
      );

      final id = await harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
        deliveryId: 'package-1',
      );

      expect(id, 'package-1');
      expect(runtime.prompts, ['inspect this']);
      expect(
        (harness.pty! as _RecordingPromptCommands).submittedPrompts,
        isEmpty,
      );
      expect(afterTurn, ['s:m']);
    },
  );

  test('tracked package TUI delivery id reuses one start', () async {
    final runtime = _FakePackageTuiRuntime();
    final harness = _DeliveryHarness.package(runtime: runtime);

    final first = await harness.delivery.deliverTrackedUserCommandToMember(
      's',
      'm',
      'inspect this',
      deliveryId: 'package-1',
    );
    final repeated = await harness.delivery.deliverTrackedUserCommandToMember(
      's',
      'm',
      'inspect this',
      deliveryId: 'package-1',
    );

    expect(first.submitted, isTrue);
    expect(repeated.submitted, isTrue);
    expect(runtime.prompts, ['inspect this']);
    expect(
      (harness.pty! as _RecordingPromptCommands).submittedPrompts,
      isEmpty,
    );
  });

  test('interrupt cancels a queued package TUI prompt', () async {
    final runtime = _FakePackageTuiRuntime()..gateStart();
    final harness = _DeliveryHarness.package(runtime: runtime);

    final send = harness.delivery.deliverUserCommandToMember(
      's',
      'm',
      'inspect this',
      directToPty: true,
      deliveryId: 'package-1',
    );
    await Future<void>.delayed(Duration.zero);
    harness.delivery.abortMemberInject('s', 'm');
    runtime.releaseStart();
    final id = await send;

    expect(id, isNull);
    expect(runtime.cancelCalls, 1);
    expect(
      (harness.pty! as _RecordingPromptCommands).submittedPrompts,
      isEmpty,
    );
  });

  test('unconfirmed first send does not block a later direct retry', () async {
    final harness = _DeliveryHarness();

    await harness.delivery.deliverUserCommandToMember(
      's',
      'm',
      'first',
      directToPty: true,
    );
    final id = await harness.delivery.deliverUserCommandToMember(
      's',
      'm',
      'retry',
      directToPty: true,
    );

    expect(id, isNotEmpty);
    expect((harness.pty! as _RecordingPromptCommands).submittedPrompts, [
      'first',
      'retry',
    ]);
  });

  test(
    'one landing send with delayed Codex confirmation has one submit',
    () async {
      final harness = _DeliveryHarness();

      final id = await harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
      );
      await harness.publishCodexPromptSubmitted('inspect this');
      await harness.flushQueuedAutomation();

      expect(id, isNotEmpty);
      expect((harness.pty! as _RecordingPromptCommands).submittedPrompts, [
        'inspect this',
      ]);
    },
  );

  test('tracked workflow delivery id reuses one PTY submission', () async {
    final harness = _DeliveryHarness();

    final first = await harness.delivery.deliverTrackedUserCommandToMember(
      's',
      'm',
      'Build the optimal TeamPilot team',
      deliveryId: 'teamgen-kickoff-workflow-123',
    );
    final repeated = await harness.delivery.deliverTrackedUserCommandToMember(
      's',
      'm',
      'Build the optimal TeamPilot team',
      deliveryId: 'teamgen-kickoff-workflow-123',
    );

    expect(first.submitted, isTrue);
    expect(repeated.submitted, isTrue);
    expect(repeated.deliveryId, first.deliveryId);
    expect((harness.pty! as _RecordingPromptCommands).submittedPrompts, [
      'Build the optimal TeamPilot team',
    ]);
  });

  test(
    'interrupt invalidates a queued direct prompt before its PTY write',
    () async {
      final commands = _BlockedQueuedPromptCommands();
      final harness = _DeliveryHarness.withCommands(commands);

      final send = harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
      );
      await commands.submitStarted.future;
      harness.delivery.abortMemberInject('s', 'm');
      commands.release.complete();
      await send;

      expect(commands.ptyWrites, isEmpty);
    },
  );

  test('successful direct submit latches the operator turn once', () async {
    final shell = await ConnectedRecordingShell.connect();
    addTearDown(shell.dispose);
    final afterTurn = <String>[];
    final commands = _RecordingPromptCommands();
    final harness = _DeliveryHarness.connected(
      shell: shell,
      commands: commands,
      onAfterTurnLatched: (sessionId, memberId) {
        afterTurn.add('$sessionId:$memberId');
      },
    );

    await harness.delivery.deliverUserCommandToMember(
      's',
      'm',
      'inspect this',
      directToPty: true,
    );

    expect(shell.session.userTurnActive, isTrue);
    expect(afterTurn, ['s:m']);
  });

  test('direct fullscreen submit waits for the commit submission', () async {
    final shell = await ConnectedRecordingShell.connect();
    addTearDown(shell.dispose);
    final tabStore = _DeliveryHarness._connectedTabStore(shell);
    final commands = TabPromptDeliveryCommands(
      executionCapabilities: AgentCatalog.instance.executionCapabilities,
      tabStore,
      automation: FullscreenPtyAutomation(
        // Non-zero CR poll window: ConnectedRecordingShell paints the submit
        // frame asynchronously after CR, which races instant()'s one-shot ACK
        // check on slower CI hosts (seen on macOS).
        timing: const PtyAutomationTiming(
          afterClear: Duration.zero,
          afterPaste: Duration.zero,
          afterCr: Duration.zero,
          afterReinject: Duration.zero,
          crMaxAttempts: 2,
          reinjectMaxAttempts: 1,
          nudgeMaxAttempts: 2,
          scanRows: 24,
          pollTimeout: Duration(seconds: 2),
          pollInterval: Duration(milliseconds: 5),
        ),
      ),
    );
    const text = 'inspect this';
    final delivery = PromptDelivery(
      id: 'delivery-direct-grid-ack',
      seat: const RuntimeSeatKey(sessionId: 's', memberId: 'm'),
      cli: AgentId('codex'),
      text: text,
      normalizedText: text,
      promptEpoch: 1,
      state: PromptDeliveryState.submitIssued,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

    await shell.emitPtyOutput('gpt-5.6-luna default · /tmp\r\n›\r\n');
    // The submit verdict rides the CLI's UserPromptSubmit hook (codex
    // hookSubmitAck), not the mirror grid.
    var hookConfirmed = false;
    var completed = false;
    final submit = commands
        .submit(delivery, canExecute: () => true, isAcked: () => hookConfirmed)
        .then((result) {
          completed = true;
          return result;
        });

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      completed,
      isFalse,
      reason: 'PTY writes alone are not proof that Codex accepted the prompt',
    );

    // Stage the paste on the grid so the paste ACK passes, then the CR lands.
    await shell.emitPtyOutput('› $text\r\n');
    unawaited(
      _emitCodexSubmitFrameAfterCr(shell, text, () => hookConfirmed = true),
    );

    expect(await submit, PromptSubmissionResult.submitted);
  });

  test(
    'unconfirmed direct submit does not return a successful delivery id',
    () async {
      final harness = _DeliveryHarness.withCommands(
        _UnconfirmedPromptCommands(),
      );

      final id = await harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
      );

      expect(id, isNull);
    },
  );

  test(
    'hook confirmation racing a stale grid ACK returns a delivery id',
    () async {
      // Regression (2026-09-04): the CR-ack poll reads the delivery fence
      // through the port's aborted predicate; the hook confirmation closes
      // that fence (state leaves submitIssued) so the poll reported aborted /
      // crStuck and the operator saw "terminal submit unconfirmed" even
      // though the CLI committed the prompt. isAcked must be authoritative.
      final shell = await ConnectedRecordingShell.connect();
      addTearDown(shell.dispose);
      final tabStore = _DeliveryHarness._connectedTabStore(shell);
      final commands = TabPromptDeliveryCommands(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        tabStore,
        // Non-zero CR poll window so the hook confirmation can land while
        // the poll is still waiting on the (stale) grid.
        automation: FullscreenPtyAutomation(
          timing: const PtyAutomationTiming(
            afterClear: Duration.zero,
            afterPaste: Duration.zero,
            afterCr: Duration.zero,
            afterReinject: Duration.zero,
            crMaxAttempts: 2,
            reinjectMaxAttempts: 1,
            nudgeMaxAttempts: 2,
            scanRows: 24,
            pollTimeout: Duration(seconds: 2),
            pollInterval: Duration(milliseconds: 5),
          ),
        ),
      );
      final coordinator = PromptDeliveryCoordinator(
        store: MemoryPromptDeliveryStore(),
        commands: commands,
      );
      const seat = RuntimeSeatKey(sessionId: 's', memberId: 'm');
      const text = 'inspect this';

      await shell.emitPtyOutput('gpt-5.6-luna default · /tmp\r\n›\r\n');
      final delivery = await coordinator.submit(
        PromptDeliveryRequest(seat: seat, cli: AgentId('codex'), text: text),
      );
      final issuing = coordinator.issueSubmit(delivery.id);
      // Stage the composer row so the paste needle ACKs; the CR then commits
      // but the grid never repaints (stale mirror) — only the
      // UserPromptSubmit hook confirms the delivery.
      await shell.emitPtyOutput('› $text\r\n');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await coordinator.onRuntimeEvent(
        RuntimeEventEnvelope(
          seat: seat,
          cli: AgentId('codex'),
          kind: RuntimeEventKind.promptSubmitted,
          occurredAt: DateTime.utc(2026, 8, 25),
          prompt: text,
          sequence: 1,
        ),
      );

      expect(await issuing, PromptSubmissionResult.submitted);
    },
  );

  test(
    'interrupt racing delivery creation prevents any direct PTY write',
    () async {
      final commands = _RecordingPromptCommands();
      final store = _GatedCreationStore();
      final harness = _DeliveryHarness.withCommands(commands, store: store);

      final send = harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
      );
      await store.started.future;
      // The interrupt lands while creation is still awaiting, before any
      // delivery id is registered for the seat.
      harness.delivery.abortMemberInject('s', 'm');
      store.release.complete();

      final id = await send;

      expect(id, isNull);
      expect(commands.submittedPrompts, isEmpty);
      final records = await store.recordsFor(
        const RuntimeSeatKey(sessionId: 's', memberId: 'm'),
      );
      expect(records.single.state, PromptDeliveryState.failed);
    },
  );

  test('no-shell direct submit does not latch the operator turn', () async {
    final afterTurn = <String>[];
    final harness = _DeliveryHarness.shellLess(
      onAfterTurnLatched: (sessionId, memberId) {
        afterTurn.add('$sessionId:$memberId');
      },
    );

    await harness.delivery.deliverUserCommandToMember(
      's',
      'm',
      'inspect this',
      directToPty: true,
    );

    expect(afterTurn, isEmpty);
  });

  test('operator stdin inject uses the prompt-delivery coordinator', () async {
    final shell = await ConnectedRecordingShell.connect();
    addTearDown(shell.dispose);
    final afterTurn = <String>[];
    final commands = _RecordingPromptCommands();
    final harness = _DeliveryHarness.connected(
      shell: shell,
      commands: commands,
      onAfterTurnLatched: (sessionId, memberId) {
        afterTurn.add('$sessionId:$memberId');
      },
    );

    await harness.delivery.deliverMemberStdin(
      's',
      'm',
      'Start idle loop.',
      automation: true,
    );

    expect(commands.submittedPrompts, ['Start idle loop.']);
    expect(afterTurn, ['s:m']);
  });

  test(
    'mail doorbell uses the prompt-delivery coordinator without latching',
    () async {
      final shell = await ConnectedRecordingShell.connect();
      addTearDown(shell.dispose);
      shell.session.activityTracker.latchBootFrameReadyForTest(
        DateTime.now().subtract(const Duration(seconds: 5)),
      );
      final commands = _RecordingPromptCommands();
      final harness = _DeliveryHarness.connected(
        shell: shell,
        commands: commands,
        onAfterTurnLatched: (_, _) {},
        cli: const AgentId('claude'),
      );

      await harness.delivery.deliverMemberStdin(
        's',
        'm',
        TeamBus.doorbellNotice,
        automation: true,
        latchUserTurn: false,
      );

      expect(commands.submittedPrompts, [TeamBus.doorbellNotice]);
      expect(
        shell.session.userTurnActive,
        isFalse,
        reason: 'mail doorbell must not latch an operator turn',
      );
    },
  );

  test(
    'hook-confirmed submit latches the turn but drops the obsolete CR',
    () async {
      final shell = await ConnectedRecordingShell.connect();
      addTearDown(shell.dispose);
      final afterTurn = <String>[];
      final harness = _DeliveryHarness.connectedReal(
        shell: shell,
        onAfterTurnLatched: (sessionId, memberId) {
          afterTurn.add('$sessionId:$memberId');
        },
      );

      final send = harness.delivery.deliverUserCommandToMember(
        's',
        'm',
        'inspect this',
        directToPty: true,
      );
      const pasteMarker = '\x1b[200~';
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!shell.ptyInputJoined.contains(pasteMarker)) {
        if (DateTime.now().isAfter(deadline)) {
          fail('paste never reached the PTY');
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      // The CLI committed the prompt mid-submit; the pending CR is now
      // obsolete and the delivery fence must still drop it (no duplicate
      // submit), while the confirmed prompt latches the operator turn.
      await harness.publishCodexPromptSubmitted('inspect this');
      await send;

      expect(afterTurn, ['s:m']);
      expect(shell.ptyInputJoined.endsWith('\r'), isFalse);
    },
  );
}

Future<void> _emitCodexSubmitFrameAfterCr(
  ConnectedRecordingShell shell,
  String text, [
  void Function()? onSubmitted,
]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!shell.ptyInputJoined.contains('\r')) {
    if (DateTime.now().isAfter(deadline)) {
      fail('direct fullscreen submit never wrote CR');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  // The staged row is row 4 in the synthetic screen. Replace that row with
  // transcript text and paint a fresh composer below it.
  await shell.emitPtyOutput('\x1b[4;1H\x1b[2K$text\r\n›\r\n');
  // Model the CLI's UserPromptSubmit hook confirming the commit.
  onSubmitted?.call();
}

final class _DeliveryHarness {
  factory _DeliveryHarness() {
    final pty = _RecordingPromptCommands();
    return _DeliveryHarness.withCommands(pty);
  }

  factory _DeliveryHarness.withCommands(
    PromptDeliveryCommands pty, {
    PromptDeliveryStore? store,
  }) {
    final coordinator = PromptDeliveryCoordinator(
      store: store ?? MemoryPromptDeliveryStore(),
      commands: pty,
    );
    final tabStore = ChatTabStore(storage: fakeHomeStorage());
    final delivery = TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      promptDeliveries: coordinator,
    );
    return _DeliveryHarness._(coordinator, pty, delivery);
  }

  factory _DeliveryHarness.package({
    required _FakePackageTuiRuntime runtime,
    void Function(String sessionId, String memberId)? onAfterTurnLatched,
  }) {
    final pty = _RecordingPromptCommands();
    final coordinator = PromptDeliveryCoordinator(
      store: MemoryPromptDeliveryStore(),
      commands: pty,
    );
    final tabStore = ChatTabStore(storage: fakeHomeStorage());
    final tab =
        ChatTab(
            info: const ChatTabInfo(id: 's', title: 'S', subtitle: ''),
            cliTeamName: '',
          )
          ..persistedSession = AppSession(
            sessionId: 's',
            workspaceId: 'workspace',
            sessionTeam: '',
            cli: const AgentId('claude'),
            createdAt: 0,
          );
    tab.attachTuiRuntime('m', runtime);
    tabStore.registerSession(tab);
    final delivery = TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      promptDeliveries: coordinator,
      onAfterTurnLatched: onAfterTurnLatched ?? (_, _) {},
    );
    return _DeliveryHarness._(coordinator, pty, delivery);
  }

  factory _DeliveryHarness.connected({
    required ConnectedRecordingShell shell,
    required PromptDeliveryCommands commands,
    required void Function(String sessionId, String memberId)
    onAfterTurnLatched,
    AgentId cli = const AgentId('codex'),
  }) {
    final tabStore = _connectedTabStore(shell, cli: cli);
    final coordinator = PromptDeliveryCoordinator(
      store: MemoryPromptDeliveryStore(),
      commands: commands,
    );
    final delivery = TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      promptDeliveries: coordinator,
      onAfterTurnLatched: onAfterTurnLatched,
    );
    return _DeliveryHarness._(coordinator, commands, delivery);
  }

  factory _DeliveryHarness.connectedReal({
    required ConnectedRecordingShell shell,
    required void Function(String sessionId, String memberId)
    onAfterTurnLatched,
  }) {
    final tabStore = _connectedTabStore(shell);
    final coordinator = PromptDeliveryCoordinator(
      store: MemoryPromptDeliveryStore(),
      commands: TabPromptDeliveryCommands(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        tabStore,
      ),
    );
    final delivery = TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      promptDeliveries: coordinator,
      onAfterTurnLatched: onAfterTurnLatched,
    );
    return _DeliveryHarness._(coordinator, coordinator.commands, delivery);
  }

  factory _DeliveryHarness.shellLess({
    required void Function(String sessionId, String memberId)
    onAfterTurnLatched,
  }) {
    final tabStore = ChatTabStore(storage: fakeHomeStorage());
    final delivery = TabMemberPtyDelivery(
      tabStore: tabStore,
      shellFactory: ChatSessionShellFactory(
        executionCapabilities: AgentCatalog.instance.executionCapabilities,
        executableResolver: () => 'unused',
      ),
      globalPresets: () => const [],
      activeTeam: () => null,
      isClosed: () => false,
      coordinationFactory: TabMemberCoordinationFactory(
        tabStore: tabStore,
        globalPresets: () => const [],
        activeTeam: () => null,
      ),
      onAfterTurnLatched: onAfterTurnLatched,
    );
    return _DeliveryHarness._(null, null, delivery);
  }

  static ChatTabStore _connectedTabStore(
    ConnectedRecordingShell shell, {
    AgentId cli = const AgentId('codex'),
  }) {
    final tabStore = ChatTabStore(storage: fakeHomeStorage());
    final tab =
        ChatTab(
            info: const ChatTabInfo(id: 's', title: 'S', subtitle: ''),
            cliTeamName: '',
          )
          ..persistedSession = AppSession(
            sessionId: 's',
            workspaceId: 'workspace',
            sessionTeam: '',
            cli: cli,
            createdAt: 0,
          );
    tab.attachShell('m', shell.session);
    tabStore.registerSession(tab);
    return tabStore;
  }

  _DeliveryHarness._(this.coordinator, this.pty, this.delivery);

  final PromptDeliveryCoordinator? coordinator;
  final PromptDeliveryCommands? pty;
  final TabMemberPtyDelivery delivery;

  Future<void> publishCodexPromptSubmitted(String prompt) =>
      coordinator!.onRuntimeEvent(
        RuntimeEventEnvelope(
          seat: const RuntimeSeatKey(sessionId: 's', memberId: 'm'),
          cli: AgentId('codex'),
          kind: RuntimeEventKind.promptSubmitted,
          occurredAt: DateTime.utc(2026, 8, 25),
          prompt: prompt,
          sequence: 1,
        ),
      );

  Future<void> flushQueuedAutomation() => Future<void>.delayed(Duration.zero);
}

final class _FakePackageTuiRuntime implements PackageTuiExecutionRuntime {
  @override
  contracts.SeatBinding? binding;
  final prompts = <String>[];
  final _starts = <String, Future<contracts.PromptReceipt>>{};
  Completer<void>? _startGate;
  int cancelCalls = 0;

  void gateStart() => _startGate = Completer<void>();
  void releaseStart() => _startGate!.complete();

  @override
  Future<contracts.PromptReceipt> startPrompt(
    String text, {
    String? deliveryId,
  }) {
    final id = deliveryId ?? 'package-${prompts.length + 1}';
    return _starts.putIfAbsent(id, () async {
      prompts.add(text);
      final gate = _startGate;
      if (gate != null) await gate.future;
      return contracts.PromptReceipt(
        deliveryId: id,
        state: contracts.PromptDeliveryState.running,
      );
    });
  }

  @override
  Future<void> cancelActivePrompt() async => cancelCalls++;

  @override
  void acknowledgePrompt({
    String? deliveryId,
    String? nativeEventId,
    String? prompt,
  }) {}

  @override
  void observeIdle({String? deliveryId}) {}

  @override
  void observeContent(
    Map<String, Object?> payload, {
    String? deliveryId,
    String? nativeEventId,
    contracts.EventCursor? sourceCursor,
    DateTime? occurredAt,
  }) {}

  @override
  Future<void> close() async {}
}

final class _BlockedQueuedPromptCommands implements PromptDeliveryCommands {
  final submitStarted = Completer<void>();
  final release = Completer<void>();
  final ptyWrites = <String>[];
  late final TerminalInputCommandQueue _queue = TerminalInputCommandQueue(
    write: ptyWrites.add,
  );

  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async {}

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async {
    submitStarted.complete();
    await release.future;
    final result = await _queue.enqueue(
      TerminalInputCommand.bytes(delivery.text, canExecute: canExecute),
    );
    return result == TerminalInputCommandResult.written
        ? PromptSubmissionResult.submitted
        : PromptSubmissionResult.dropped;
  }
}

final class _RecordingPromptCommands implements PromptDeliveryCommands {
  final List<String> submittedPrompts = [];

  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async {}

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async {
    if (!canExecute()) return PromptSubmissionResult.dropped;
    submittedPrompts.add(delivery.text);
    return PromptSubmissionResult.submitted;
  }
}

final class _UnconfirmedPromptCommands implements PromptDeliveryCommands {
  @override
  Future<void> stage(
    PromptDelivery delivery, {
    required bool Function() canExecute,
  }) async {}

  @override
  Future<PromptSubmissionResult> submit(
    PromptDelivery delivery, {
    required bool Function() canExecute,
    bool Function()? isAcked,
  }) async => PromptSubmissionResult.unconfirmed;
}

final class _GatedCreationStore implements PromptDeliveryStore {
  _GatedCreationStore() : _inner = MemoryPromptDeliveryStore();

  final MemoryPromptDeliveryStore _inner;
  final started = Completer<void>();
  final release = Completer<void>();

  Future<List<PromptDelivery>> recordsFor(RuntimeSeatKey seat) =>
      _inner.forSeat(seat);

  @override
  Future<List<PromptDelivery>> activeFor(RuntimeSeatKey seat) =>
      _inner.activeFor(seat);

  @override
  Future<PromptDelivery?> read(String id) => _inner.read(id);

  @override
  Future<void> save(PromptDelivery delivery) async {
    if (!started.isCompleted) {
      started.complete();
      await release.future;
    }
    await _inner.save(delivery);
  }

  @override
  Future<List<PromptDelivery>> forSeat(RuntimeSeatKey seat) =>
      _inner.forSeat(seat);

  @override
  Future<Set<RuntimeSeatKey>> seatsForSession(String sessionId) =>
      _inner.seatsForSession(sessionId);
}
