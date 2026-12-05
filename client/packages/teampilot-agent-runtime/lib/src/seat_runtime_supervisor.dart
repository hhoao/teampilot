import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_state.dart';

final class SeatRuntimeSupervisor {
  SeatRuntimeSupervisor({
    required this.connector,
    required this.recovery,
    required this.logger,
    required this.eventIngress,
    required DateTime Function() clock,
    required String Function() idGenerator,
  }) : _clock = clock,
       _idGenerator = idGenerator;

  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final RuntimeEventIngress eventIngress;
  final DateTime Function() _clock;
  final String Function() _idGenerator;
  final _seats = <SeatRef, SeatRuntime>{};

  /// Binding supplied when each seat was opened. Kept separately because a
  /// live [SeatRuntime] may add a discovered native session to its own binding.
  final _openedBindings = <SeatRef, SeatBinding>{};
  bool _disposed = false;

  SeatRuntime? get(SeatRef seat) => _seats[seat];

  SeatRuntime open(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('supervisor is disposed');
    final existing = _seats[seat];
    if (existing != null) {
      if (_isReusable(existing)) {
        if (_openedBindings[seat] != binding) {
          throw StateError(
            'seat ${seat.sessionId}/${seat.memberId} is already bound to '
            'a different binding',
          );
        }
        return existing;
      }
      unawaited(
        existing.dispose().catchError((Object error, StackTrace stackTrace) {
          logger.error(
            'failed to dispose replaced seat runtime',
            error: error,
            stackTrace: stackTrace,
          );
        }),
      );
    }
    final runtime = SeatRuntime(
      binding: binding,
      seat: seat,
      connector: connector,
      recovery: recovery,
      logger: logger,
      eventIngress: eventIngress,
      clock: _clock,
      idGenerator: _idGenerator,
    );
    _seats[seat] = runtime;
    _openedBindings[seat] = binding;
    return runtime;
  }

  Future<void> close(SeatRef seat) async {
    final runtime = _seats.remove(seat);
    _openedBindings.remove(seat);
    if (runtime != null) await runtime.dispose();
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
    _openedBindings.clear();
    await Future.wait(runtimes.map((runtime) => runtime.dispose()));
  }

  bool _isReusable(SeatRuntime runtime) =>
      runtime.snapshot.lifecycle != SeatLifecycleState.ended &&
      runtime.snapshot.lifecycle != SeatLifecycleState.failed &&
      runtime.snapshot.lifecycle != SeatLifecycleState.disposed;
}
