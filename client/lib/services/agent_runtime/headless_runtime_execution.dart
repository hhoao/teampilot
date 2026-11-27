import 'dart:async';

import 'package:teampilot_agent_api/teampilot_agent_api.dart' as api;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_headless/teampilot_agent_headless.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

import '../cli/registry/agent_ports/agent_catalog.dart' as legacy;
import '../storage/home_storage.dart';
import '../storage/runtime_context.dart';
import 'headless_launch_plan.dart';
import 'local_execution.dart';
import 'production_agent_runtime.dart';
import 'production_seat_connector.dart';

final class HeadlessRuntimeExecution {
  HeadlessRuntimeExecution({
    required this.storage,
    required this.runtimeOwner,
    required this.registry,
    required this.capability,
    required this.context,
    required this.provision,
    required this.executable,
    required this.timeout,
  });

  final HomeStorage storage;
  final ProductionAgentRuntimeOwner? runtimeOwner;
  final legacy.AgentCapabilityCatalog registry;
  final api.HeadlessCapability capability;
  final api.HeadlessLaunchContext context;
  final api.HeadlessProvisionResult provision;
  final String executable;
  final Duration timeout;

  Future<({String text, String rawStdout, int exitCode})> run({
    required void Function(String line) onLine,
  }) async {
    final storageContext = storage.context;
    if (storageContext.mode != StorageBackendMode.native) {
      throw StateError(
        'Headless package runtime supports native home planes only; '
        'remote execution is not configured',
      );
    }
    final runtimeOwner = this.runtimeOwner;
    if (runtimeOwner == null) {
      throw StateError('Agent runtime owner is not configured');
    }
    final composed = await runtimeOwner.currentRuntime();
    final environment = composed.environment;
    final agentId = AgentId(context.agent);
    final fileSystem = composed.services
        .require<AgentPlatformServices>()
        .fileSystem;
    final plan =
        await HeadlessLaunchPlanBuilder(
          registry: composed.runtime.registry,
          fileSystem: fileSystem,
          launchPermissionPolicy: const LocalLaunchPermissionPolicy(),
        ).build(
          capability: capability,
          context: context,
          provision: provision,
          executable: executable,
          environment: environment,
          agentId: agentId,
          sessionId:
              context.fixedSessionId ??
              'headless-${DateTime.now().microsecondsSinceEpoch}',
          securityPolicy: context.securityPolicy,
        );
    HeadlessSeatChannel? headlessChannel;
    runtimeOwner.registerHeadlessPlan(
      plan,
      environment,
      HeadlessConnectionOptions(
        timeout: timeout,
        promptViaStdin: context.promptViaStdin,
        onHeadlessChannel: (channel) => headlessChannel = channel,
        onLine: (line) {
          if (line.isNotEmpty) onLine(line);
        },
      ),
    );
    final seatRef = SeatRef(
      sessionId: plan.intent.seat.sessionId,
      memberId: plan.intent.seat.memberId,
    );
    final seat = composed.runtime.createSeat(
      SeatBinding(
        agentId: plan.intent.agentId,
        environment: environment,
        workTarget: plan.intent.target,
        protocol: plan.intent.protocol,
        transport: plan.intent.transport,
        launchPlanDigest: plan.digest,
        securityPolicy: plan.security.policy,
        launchSnapshot: SeatLaunchSnapshot(
          agentId: plan.intent.agentId,
          flavorId: plan.intent.agentId.value,
          provider: plan.intent.provider,
          model: plan.intent.model,
          security: plan.intent.security,
        ),
      ),
      seatRef,
    );
    try {
      await seat.start();
      await _waitUntil(
        () => seat.snapshot.lifecycle == SeatLifecycleState.ready,
      );
      final receipt = await seat.submitPrompt(
        PromptRequest(
          seat: seatRef,
          text: context.prompt,
          idempotencyKey: 'headless-prompt',
        ),
      );
      if (receipt.state != PromptDeliveryState.completed) {
        throw StateError(
          seat.snapshot.error ?? 'Headless turn did not complete',
        );
      }
      final result = headlessChannel?.result;
      if (result == null) throw StateError('Headless result is unavailable');
      return (
        text: result.text,
        rawStdout: result.rawStdout,
        exitCode: result.exitCode,
      );
    } finally {
      try {
        await composed.runtime.closeSeat(seatRef);
      } finally {
        runtimeOwner.unregisterHeadlessPlan(plan.digest, environment);
      }
    }
  }
}

Future<void> _waitUntil(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  if (!predicate()) {
    throw TimeoutException('Headless seat did not become ready');
  }
}
