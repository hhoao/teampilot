import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    hide RuntimeEventIngress;
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'events/runtime_event_ingress.dart';
import 'projection/interaction_dispatcher.dart';
import 'projection/projection_runner.dart';
import 'projection/runtime_projection.dart';
import 'seat_ref.dart';
import 'seat_runtime.dart';
import 'seat_runtime_supervisor.dart';
import 'seat_state.dart';

final class AgentRuntime {
  AgentRuntime({
    required this.registry,
    required this.services,
    required this.environment,
    required this.connector,
    required this.recovery,
    required this.logger,
    required RuntimeEventJournal journal,
    required EventPublisher publisher,
    required DateTime Function() clock,
    required String Function() idGenerator,
    List<RuntimeProjection> projections = const [],
    HistoryReader? historyReader,
  }) : _journal = journal,
       _publisher = publisher,
       _projections = List.unmodifiable(projections),
       _historyReader = historyReader {
    for (final definition in registry.all) {
      for (final port in definition.manifest.requiredPorts) {
        if (!services.supports(port)) {
          throw AgentConfigurationException(
            '${definition.id.value}: required host port $port is not available',
          );
        }
      }
    }
    _eventIngress = RuntimeEventIngress(
      journal: journal,
      publisher: publisher,
      idGenerator: idGenerator,
      clock: clock,
    );
    _supervisor = SeatRuntimeSupervisor(
      connector: connector,
      recovery: recovery,
      logger: logger,
      eventIngress: _eventIngress,
      clock: clock,
      idGenerator: idGenerator,
    );
    _dispatcher = InteractionDispatcher(publisher: publisher);
  }

  final AgentRegistry registry;
  final AgentHostServices services;
  final EnvironmentRevision environment;
  final SeatConnector connector;
  final SeatRecoveryHandler recovery;
  final AgentRuntimeLogger logger;
  final RuntimeEventJournal _journal;
  final EventPublisher _publisher;
  final List<RuntimeProjection> _projections;
  final HistoryReader? _historyReader;
  final Map<SeatRef, List<ProjectionRunner>> _projectionRunners = {};
  late final RuntimeEventIngress _eventIngress;
  late final SeatRuntimeSupervisor _supervisor;
  late final InteractionDispatcher _dispatcher;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  EventPublisher get events => _publisher;

  Stream<InteractionRequest> get interactionRequests => _dispatcher.requests;

  HistoryReader? get history => _historyReader;

  SeatRuntime? seat(SeatRef seat) => _supervisor.get(seat);

  Future<SeatInteractionResponse> pendingInteraction(
    EventSeatRef seat,
    String interactionId,
  ) => _dispatcher.pending(seat, interactionId);

  Future<void> respond(
    EventSeatRef seat,
    SeatInteractionResponse response,
  ) async {
    final runtime = _supervisor.get(
      SeatRef(sessionId: seat.sessionId, memberId: seat.memberId),
    );
    if (runtime == null) {
      throw StateError('No runtime seat exists for $seat');
    }
    await runtime.respond(response);
    _dispatcher.respond(seat, response);
  }

  SeatRuntime createSeat(SeatBinding binding, SeatRef seat) {
    if (_disposed) throw StateError('agent runtime is disposed');
    if (binding.environment != environment) {
      throw StateError('seat environment does not match its agent runtime');
    }
    registry.require(binding.agentId);
    final previous = _supervisor.get(seat);
    if (previous != null && _isTerminal(previous)) {
      unawaited(_stopProjections(seat));
    }
    final runtime = _supervisor.open(binding, seat);
    if (!identical(previous, runtime)) {
      final eventSeat = EventSeatRef(
        sessionId: seat.sessionId,
        memberId: seat.memberId,
      );
      final runners = <ProjectionRunner>[];
      _projectionRunners[seat] = runners;
      for (final projection in _projections) {
        final runner = ProjectionRunner(
          journal: _journal,
          publisher: _publisher,
          projection: projection,
          initialState: RuntimeProjectionState(),
        );
        runners.add(runner);
        unawaited(_attachProjection(runner, eventSeat));
      }
    }
    return runtime;
  }

  Future<void> closeSeat(SeatRef seat) async {
    await _supervisor.close(seat);
    await _stopProjections(seat);
  }

  Future<void> closeSession(String sessionId) async {
    await _supervisor.closeSession(sessionId);
    final seats = _projectionRunners.keys
        .where((seat) => seat.sessionId == sessionId)
        .toList(growable: false);
    await Future.wait(seats.map(_stopProjections));
  }

  Future<void> dispose() => _disposeFuture ??= _dispose();

  Future<void> _dispose() async {
    if (_disposed) return;
    _disposed = true;
    Object? failure;
    StackTrace? failureStackTrace;
    final actions = <Future<void> Function()>[
      _supervisor.dispose,
      // Drain and publish control events emitted while seats close before the
      // projection and interaction subscriptions are torn down.
      _eventIngress.close,
      () async {
        final runners = _projectionRunners.values
            .expand((runners) => runners)
            .toList(growable: false);
        _projectionRunners.clear();
        await Future.wait(runners.map((runner) => runner.close()));
      },
      _dispatcher.close,
      () async {
        await _historyReader?.close();
      },
    ];
    for (final action in actions) {
      try {
        await action();
      } on Object catch (error, stackTrace) {
        failure ??= error;
        failureStackTrace ??= stackTrace;
      }
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure, failureStackTrace!);
    }
  }

  Future<void> _attachProjection(
    ProjectionRunner runner,
    EventSeatRef seat,
  ) async {
    try {
      await runner.attach(seat);
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        logger.error(
          'failed to attach runtime projection',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  Future<void> _stopProjections(SeatRef seat) async {
    final runners =
        _projectionRunners.remove(seat) ?? const <ProjectionRunner>[];
    try {
      await Future.wait(runners.map((runner) => runner.detach()));
    } finally {
      await Future.wait(runners.map((runner) => runner.close()));
    }
  }

  bool _isTerminal(SeatRuntime runtime) {
    final lifecycle = runtime.snapshot.lifecycle;
    return lifecycle == SeatLifecycleState.ended ||
        lifecycle == SeatLifecycleState.failed ||
        lifecycle == SeatLifecycleState.disposed;
  }
}
