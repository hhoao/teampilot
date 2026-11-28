import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';
import 'package:uuid/uuid.dart';

import '../../app/bootstrap/agent_runtime_composition.dart';
import '../terminal/terminal_session.dart';
import 'local_execution.dart';
import 'production_seat_connector.dart';
import 'tui_host_adapter.dart';
import 'tui_launch_plan.dart';

abstract interface class PackageTuiExecutionRuntime {
  /// Runtime-issued binding for the live seat, once started.
  SeatBinding? get binding;

  Future<PromptReceipt> startPrompt(String text, {String? deliveryId});
  Future<void> cancelActivePrompt();
  void acknowledgePrompt({
    String? deliveryId,
    String? nativeEventId,
    String? prompt,
  });
  void observeIdle({String? deliveryId});
  void observeContent(
    Map<String, Object?> payload, {
    String? deliveryId,
    String? nativeEventId,
    EventCursor? sourceCursor,
    DateTime? occurredAt,
  });
  Future<void> close();
}

final class ProductionTuiSessionRuntime implements PackageTuiExecutionRuntime {
  ProductionTuiSessionRuntime({
    required this.runtimeOwner,
    required this.shell,
    required this.agentId,
    required this.sessionId,
    required this.memberId,
    required this.configDirectory,
    required this.securityPolicy,
    this.providerId = '',
    this.modelId = '',
    this.resumeSessionId,
    this.transport = ExecutionTransport.localPty,
  });

  final PackageTuiRuntimeOwner runtimeOwner;
  final TerminalSession shell;
  final AgentId agentId;
  final String sessionId;
  final String memberId;
  final String configDirectory;
  final LaunchSecurityPolicy securityPolicy;
  final String providerId;
  final String modelId;
  final String? resumeSessionId;
  final ExecutionTransport transport;

  final _events = StreamController<TuiProtocolEvent>();
  final _uuid = Uuid();
  final _promptStarts = <String, Future<PromptReceipt>>{};
  final _finishedPrompts = <String, PromptReceipt>{};
  final _promptTexts = <String, String>{};
  late final TerminalSessionByteChannel _channel;
  ComposedAgentRuntime? _composed;
  SeatRuntime? _seat;
  LaunchPlan? _plan;
  EnvironmentRevision? _environment;
  bool _closed = false;

  SeatRef get seatRef => SeatRef(sessionId: sessionId, memberId: memberId);

  /// The runtime-issued binding for the live seat, once [start] opened one.
  SeatBinding? get binding => _seat?.snapshot.binding;

  void prepare() {
    if (_closed || _channelInitialized) {
      throw StateError('TUI session runtime cannot be prepared twice');
    }
    _channel = TerminalSessionByteChannel(shell);
    _channelInitialized = true;
  }

  bool _channelInitialized = false;

  Future<void> start(PreparedTerminalSpawn spawn) async {
    if (!_channelInitialized || _closed) {
      throw StateError('TUI session runtime must be prepared before start');
    }
    final composed = await runtimeOwner.currentRuntime();
    if (_closed) return;
    final definition = composed.runtime.registry.require(agentId);
    final behavior = definition.capabilities
        .whereType<api.TerminalBehaviorCapability>()
        .firstOrNull;
    if (behavior == null ||
        !definition.capabilities.any(
          (capability) => capability is api.PackageTuiExecutionCapability,
        )) {
      throw UnsupportedError('${agentId.value} has no package TUI capability');
    }
    final environment = composed.environment;
    final plan =
        await TuiLaunchPlanBuilder(
          registry: composed.runtime.registry,
          fileSystem: composed.services
              .require<AgentPlatformServices>()
              .fileSystem,
          launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
        ).build(
          environment: environment,
          agentId: agentId,
          sessionId: sessionId,
          memberId: memberId,
          executable: spawn.executable,
          arguments: spawn.arguments,
          spawnEnvironment: spawn.environment,
          configDirectory: configDirectory,
          workingDirectory: spawn.workingDirectory,
          securityPolicy: securityPolicy,
          providerId: providerId,
          modelId: modelId,
          resumeSessionId: resumeSessionId,
          transport: transport,
          targetKind: transport == ExecutionTransport.sshPty
              ? WorkTargetKind.ssh
              : WorkTargetKind.local,
        );
    if (_closed) return;
    _composed = composed;
    _environment = environment;
    _plan = plan;
    runtimeOwner.registerTuiPlan(
      plan,
      environment,
      TuiConnectionOptions(
        channel: _channel,
        config: tuiProtocolConfigFor(behavior),
        surfaceFactory: (_) => TerminalEngineTuiSurface(shell.engine),
        eventsFactory: (_) => _events.stream,
      ),
    );
    final seat = composed.runtime.createSeat(
      SeatBinding(
        agentId: agentId,
        environment: environment,
        workTarget: plan.intent.target,
        protocol: plan.intent.protocol,
        transport: plan.intent.transport,
        launchPlanDigest: plan.digest,
        securityPolicy: plan.security.policy,
        nativeSession: plan.intent.resume?.nativeSession,
        launchSnapshot: SeatLaunchSnapshot(
          agentId: agentId,
          flavorId: agentId.value,
          provider: plan.intent.provider,
          model: plan.intent.model,
          security: plan.intent.security,
        ),
      ),
      seatRef,
    );
    _seat = seat;
    try {
      await seat.start();
      await seat.snapshots
          .firstWhere(
            (snapshot) =>
                snapshot.lifecycle == SeatLifecycleState.ready ||
                snapshot.lifecycle == SeatLifecycleState.failed ||
                snapshot.lifecycle == SeatLifecycleState.ended,
          )
          .timeout(behavior.startupDeadline);
      if (seat.snapshot.lifecycle != SeatLifecycleState.ready) {
        throw StateError(
          'TUI seat did not become ready: ${seat.snapshot.error}',
        );
      }
    } on Object {
      await close();
      rethrow;
    }
  }

  @override
  Future<PromptReceipt> startPrompt(String text, {String? deliveryId}) {
    final seat = _seat;
    if (seat == null || _closed) {
      throw StateError('TUI session runtime is not ready');
    }
    final id = deliveryId ?? _uuid.v4();
    final existing = _promptTexts[id];
    if (existing != null && existing != text) {
      throw StateError('delivery id $id already has different text');
    }
    _promptTexts[id] = text;
    final finished = _finishedPrompts[id];
    if (finished != null) return Future<PromptReceipt>.value(finished);
    return _promptStarts.putIfAbsent(id, () {
      final completion = seat.submitPrompt(
        PromptRequest(seat: seatRef, text: text, idempotencyKey: id),
      );
      unawaited(
        completion.then<void>((receipt) {
          _finishedPrompts[id] = receipt;
        }, onError: (Object _, StackTrace __) {}),
      );
      bool accepted(PromptReceipt receipt) =>
          receipt.deliveryId == id &&
          (receipt.state == PromptDeliveryState.acknowledged ||
              receipt.state == PromptDeliveryState.running ||
              receipt.state.isTerminal);
      final current = seat.snapshot.activeDelivery;
      final started = current != null && accepted(current)
          ? Future<PromptReceipt>.value(current)
          : seat.snapshots
                .map((snapshot) => snapshot.activeDelivery)
                .where((receipt) => receipt != null)
                .cast<PromptReceipt>()
                .firstWhere(accepted);
      return started.whenComplete(() {
        _promptStarts.remove(id);
      });
    });
  }

  @override
  Future<void> cancelActivePrompt() async {
    final seat = _seat;
    if (seat == null || _closed) return;
    final active = seat.snapshot.activeDelivery;
    if (active == null || active.state.isTerminal) return;
    await seat.cancel(active);
  }

  @override
  void acknowledgePrompt({
    String? deliveryId,
    String? nativeEventId,
    String? prompt,
  }) {
    if (_closed) return;
    final expected = _promptTexts[deliveryId ?? ''];
    if (prompt != null && expected != null && prompt != expected) return;
    _events.add(
      TuiHookAcknowledged(deliveryId: deliveryId, nativeEventId: nativeEventId),
    );
  }

  @override
  void observeIdle({String? deliveryId}) {
    if (_closed) return;
    _events.add(TuiIdleObserved(deliveryId: deliveryId));
  }

  void observeCancellation({String? deliveryId}) {
    if (_closed) return;
    _events.add(TuiTurnCancelled(deliveryId: deliveryId));
  }

  @override
  void observeContent(
    Map<String, Object?> payload, {
    String? deliveryId,
    String? nativeEventId,
    EventCursor? sourceCursor,
    DateTime? occurredAt,
  }) {
    if (_closed) return;
    _events.add(
      TuiContentObserved(
        payload: payload,
        deliveryId: deliveryId,
        nativeEventId: nativeEventId,
        sourceCursor: sourceCursor,
        occurredAt: occurredAt,
      ),
    );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final composed = _composed;
    final plan = _plan;
    final environment = _environment;
    try {
      if (_seat != null && composed != null) {
        await composed.runtime.closeSeat(seatRef);
      } else if (_channelInitialized) {
        await _channel.close();
      }
    } finally {
      if (plan != null && environment != null) {
        runtimeOwner.unregisterTuiPlan(plan.digest, environment);
      }
      unawaited(_events.close());
    }
  }
}

TuiProtocolConfig tuiProtocolConfigFor(
  api.TerminalBehaviorCapability behavior,
) {
  final readiness = behavior.inputReadiness;
  return TuiProtocolConfig(
    crAckConfig: TuiCrAckConfig(
      strategy: switch (behavior.fullscreenCrAckStrategy) {
        api.FullscreenCrAckStrategy.anchorCellClears =>
          TuiCrAckStrategy.anchorCellClears,
        api.FullscreenCrAckStrategy.composerMovesDown =>
          TuiCrAckStrategy.composerMovesDown,
        api.FullscreenCrAckStrategy.timed => TuiCrAckStrategy.timed,
      },
      hookSubmitAck: behavior.usesHookSubmitAck,
      pasteBaseline: behavior.usesPasteBaseline,
      pasteZoneBottomPad: behavior.pasteZoneBottomPad,
    ),
    readiness: TuiInputReadiness(
      readyNeedles: readiness.readyNeedles,
      bootGateNeedles: readiness.bootGateNeedles,
      readyDwell: readiness.readyDwell,
    ),
    pasteSettle: behavior.fullScreenPasteSettleDelay,
    interruptPlan: TuiInterruptPlan(
      steps: behavior.interruptPlan.steps,
      gapBetweenSteps: behavior.interruptPlan.gapBetweenSteps,
    ),
    dismissMentionPopup: behavior.mentionAutocompletePopup,
    bootGateNudgeGap: const Duration(milliseconds: 600),
  );
}
