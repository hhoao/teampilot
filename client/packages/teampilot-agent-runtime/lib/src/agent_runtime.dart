import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_runtime_supervisor.dart';

final class AgentRuntime {
  AgentRuntime({
    required this.registry,
    required this.services,
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _supervisor = SeatRuntimeSupervisor(
         connector: connector,
         recovery: recovery,
         logger: logger,
         idGenerator: idGenerator,
       );

  final AgentRegistry registry;
  final AgentHostServices services;
  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final SeatRuntimeSupervisor _supervisor;
  bool _disposed = false;

  SeatRuntime? seat(SeatRef seat) => _supervisor.get(seat);

  SeatRuntime createSeat(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('agent runtime is disposed');
    registry.require(binding.agentId);
    return _supervisor.open(binding, seat);
  }

  Future<void> closeSeat(SeatRef seat) => _supervisor.close(seat);

  Future<void> closeSession(String sessionId) =>
      _supervisor.closeSession(sessionId);

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _supervisor.dispose();
  }
}
