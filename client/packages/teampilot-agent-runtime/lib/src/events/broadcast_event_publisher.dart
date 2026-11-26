import 'dart:async';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// In-memory fan-out of durable envelopes to all current live subscribers.
final class BroadcastEventPublisher implements EventPublisher {
  final _controller = StreamController<EventEnvelope>.broadcast();
  Future<void>? _closeFuture;
  bool _closed = false;

  @override
  Stream<EventEnvelope> get events => _controller.stream;

  @override
  void publish(EventEnvelope envelope) {
    if (_closed) throw StateError('Event publisher is closed');
    _controller.add(envelope);
  }

  @override
  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closed = true;
    unawaited(_controller.close());
  }
}
