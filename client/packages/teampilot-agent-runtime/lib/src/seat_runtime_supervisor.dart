import 'dart:async';

import 'runtime_ports.dart';
import 'seat_binding.dart';
import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_state.dart';

final class SeatRuntimeSupervisor {
  SeatRuntimeSupervisor({
    required this.connector,
    required this.recovery,
    required this.logger,
    required String Function() idGenerator,
  }) : _idGenerator = idGenerator;

  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final String Function() _idGenerator;
  final _seats = <SeatRef, SeatRuntime>{};
  bool _disposed = false;

  SeatRuntime? get(SeatRef seat) => _seats[seat];

  SeatRuntime open(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('supervisor is disposed');
    final existing = _seats[seat];
    if (existing != null && _isReusable(existing)) return existing;
    if (existing != null) unawaited(existing.dispose());
    final runtime = SeatRuntime(
      binding: binding,
      seat: seat,
      connector: connector,
      recovery: recovery,
      logger: logger,
      idGenerator: _idGenerator,
    );
    _seats[seat] = runtime;
    return runtime;
  }

  Future<void> close(SeatRef seat) async {
    final runtime = _seats.remove(seat);
    if (runtime != null) await runtime.close();
  }

  Future<void> closeSession(String sessionId) async {
    final seats = _seats.entries
        .where((entry) => entry.key.sessionId == sessionId)
        .map((entry) => entry.key)
        .toList(growable: false);
    await Future.wait(seats.map(close));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final runtimes = _seats.values.toList(growable: false);
    _seats.clear();
    await Future.wait(runtimes.map((runtime) => runtime.dispose()));
  }

  bool _isReusable(SeatRuntime runtime) =>
      runtime.snapshot.lifecycle != SeatLifecycleState.ended &&
      runtime.snapshot.lifecycle != SeatLifecycleState.failed &&
      runtime.snapshot.lifecycle != SeatLifecycleState.disposed;
}
