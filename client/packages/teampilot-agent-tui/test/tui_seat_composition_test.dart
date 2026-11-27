import 'dart:convert';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:test/test.dart';

import '../../teampilot-agent-contracts/test/fixtures/canonical_agent_events.dart';
import 'support/controlled_tui_protocol_events.dart';
import 'support/scripted_tui_surface.dart';

void main() {
  test(
    'composite connector TUI driver and seat runtime complete a prompt',
    () async {
      final channel = InMemoryByteChannel();
      final surface = ScriptedTuiSurface.fromRows(['> ready'], cursorRow: 0);
      final events = ControlledTuiProtocolEvents();
      final connector = CompositeSeatConnector(
        transport: _SingleTransport(channel),
        driver: TuiProtocolDriver(
          config: const TuiProtocolConfig(
            timing: TuiAutomationTiming.controlledTiming,
            bootQuietAfter: Duration.zero,
            readinessPollInterval: Duration(milliseconds: 1),
            crAckConfig: TuiCrAckConfig(hookSubmitAck: true),
          ),
          surfaceFactory: (_) => surface,
          eventsFactory: (_) => events.stream,
          eventDecoder: const ConservativeTuiEventDecoder(),
        ),
        launchPlanResolver: const _Resolver(),
        planApplier: const _FakeApplier(),
      );
      final journal = JsonlEventJournal(
        journalRoot: '/journal',
        storage: MemoryEventStorage(),
        eventIdGenerator: () => 'event-generated',
        clock: () => DateTime.utc(2026, 11, 27),
      );
      final seat = SeatRuntime(
        binding: _binding,
        seat: const SeatRef(sessionId: 's', memberId: 'm'),
        connector: connector,
        recovery: _Recovery(),
        logger: _Logger(),
        eventIngress: RuntimeEventIngress(
          journal: journal,
          publisher: BroadcastEventPublisher(),
          idGenerator: () => 'event-generated',
          clock: () => DateTime.utc(2026, 11, 27),
        ),
        clock: () => DateTime.utc(2026, 11, 27),
        idGenerator: () => 'generated',
      );
      addTearDown(() async {
        await seat.close();
        await events.close();
      });

      await seat.start();
      final ready = _waitForSnapshot(
        seat,
        (snapshot) => snapshot.lifecycle == SeatLifecycleState.ready,
      );
      channel.emitStdout(utf8.encode('ready\n'));
      surface.show(['> ready'], cursorRow: 0);
      await ready;

      surface.show(['> hello'], cursorRow: 0);
      final receiptFuture = seat.submitPrompt(
        const PromptRequest(
          seat: SeatRef(sessionId: 's', memberId: 'm'),
          text: 'hello',
          idempotencyKey: 'd1',
        ),
      );
      await _waitFor(
        () => channel.written.any(
          (bytes) => utf8.decode(bytes).startsWith('\x1b[200~hello'),
        ),
      );
      events.emit(const TuiHookAcknowledged(deliveryId: 'd1'));
      for (final record in canonicalAgentEventRecords) {
        events.emit(
          TuiContentObserved(
            payload: record,
            nativeEventId: record['nativeEventId'] as String?,
          ),
        );
      }
      events.emit(const TuiIdleObserved(deliveryId: 'd1'));
      final receipt = await receiptFuture;

      expect(receipt.state, PromptDeliveryState.completed);
      await _waitForJournal(journal, EventSource.tui, 5);
      expect(seat.snapshot.turn, TurnState.completed);
      expect(seat.snapshot.lifecycle, SeatLifecycleState.ready);
      expect(seat.snapshot.binding.protocol, AgentProtocol.tui);
      final journaled = await journal
          .replay(const EventSeatRef(sessionId: 's', memberId: 'm'))
          .toList();
      expect(
        journaled
            .where((event) => event.source == EventSource.tui)
            .map((event) => event.payload),
        expectedCanonicalAgentEvents,
      );
    },
  );
}

final _workTarget = WorkTargetRef(
  id: 'local',
  kind: WorkTargetKind.local,
  path: '/work',
  pathStyle: PlanPathStyle.posix,
);

final _launchPlan = LaunchPlan(
  intent: LaunchIntent(
    agentId: const AgentId('fake'),
    seat: const SeatScope(sessionId: 's', memberId: 'm'),
    target: _workTarget,
    protocol: AgentProtocol.tui,
    transport: ExecutionTransport.localPty,
    provider: ProviderSelection(id: 'fake'),
    model: const ModelSelection(id: 'fake', providerId: 'fake'),
    security: SecurityPolicyRequest(policy: LaunchSecurityPolicy.fullAccess),
  ),
  spawn: SpawnPlan(
    executable: 'fake',
    arguments: ['--tui'],
    environment: {},
    workingDirectory: '/work',
    channelRequirements: const ChannelRequirements(
      requiresPty: true,
      supportsInput: true,
      supportsOutput: true,
      supportsError: true,
    ),
  ),
  config: ApplyPlan(
    workRoot: '/work',
    pathStyle: PlanPathStyle.posix,
    operations: [],
  ),
  protocol: const ProtocolPlan(protocol: AgentProtocol.tui),
  security: SecurityPlan(policy: LaunchSecurityPolicy.fullAccess),
);

final _binding = SeatBinding(
  agentId: _launchPlan.intent.agentId,
  environment: const EnvironmentRevision(planeId: 'home', revision: 1, rootIdentity: '/test-home'),
  workTarget: _workTarget,
  protocol: AgentProtocol.tui,
  transport: ExecutionTransport.localPty,
  launchPlanDigest: _launchPlan.digest,
  securityPolicy: LaunchSecurityPolicy.fullAccess,
  launchSnapshot: SeatLaunchSnapshot(
    agentId: _launchPlan.intent.agentId,
    flavorId: 'fake',
    provider: _launchPlan.intent.provider,
    model: _launchPlan.intent.model,
    security: _launchPlan.intent.security,
  ),
);

Future<void> _waitForSnapshot(
  SeatRuntime seat,
  bool Function(SeatSnapshot snapshot) predicate,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate(seat.snapshot) && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(seat.snapshot), isTrue);
}

Future<void> _waitForJournal(
  JsonlEventJournal journal,
  EventSource source,
  int count,
) async {
  final seat = const EventSeatRef(sessionId: 's', memberId: 'm');
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  var actual = 0;
  while (actual < count && DateTime.now().isBefore(deadline)) {
    final events = await journal.replay(seat).toList();
    actual = events.where((event) => event.source == source).length;
    if (actual < count) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
  expect(actual, count);
}

Future<void> _waitFor(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(predicate(), isTrue);
}

final class _SingleTransport implements ByteTransport {
  _SingleTransport(this.channel);

  final ByteChannel channel;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async => channel;
}

final class _Resolver implements LaunchPlanResolver {
  const _Resolver();

  @override
  LaunchPlan resolve(SeatBinding binding) => _launchPlan;
}

final class _FakeApplier implements PlanApplier {
  const _FakeApplier();

  @override
  Future<ApplyResult> apply(ApplyPlan plan) async =>
      ApplyResult(status: ApplyStatus.completed);
}

final class _Recovery implements SeatRecoveryHandler {
  @override
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  }) async => SeatRecoveryOutcome.recovered;
}

final class _Logger implements AgentRuntimeLogger {
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
}
