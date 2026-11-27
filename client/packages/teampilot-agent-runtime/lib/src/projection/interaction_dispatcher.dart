import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class InteractionRequest with Equatable {
  const InteractionRequest({required this.seat, required this.interaction});

  final EventSeatRef seat;
  final SeatInteraction interaction;

  @override
  List<Object?> get props => [seat, interaction];
}

/// Correlates permission/question responses without putting side effects in the
/// pure runtime projection.
final class InteractionDispatcher {
  InteractionDispatcher({required EventPublisher publisher}) {
    _subscription = publisher.events.listen(
      _onEvent,
      onError: (Object error, StackTrace stackTrace) {
        if (!_closed) _requests.addError(error, stackTrace);
      },
    );
  }

  final _requests = StreamController<InteractionRequest>.broadcast();
  final Map<(EventSeatRef, String), Completer<SeatInteractionResponse>>
  _pending = {};
  final Set<(EventSeatRef, String)> _seen = {};
  late final StreamSubscription<EventEnvelope> _subscription;
  bool _closed = false;
  Future<void>? _closeFuture;

  Stream<InteractionRequest> get requests => _requests.stream;

  Future<SeatInteractionResponse> pending(EventSeatRef seat, String id) {
    final key = (seat, id);
    final existing = _pending[key];
    if (existing != null) return existing.future;
    if (_closed || _seen.contains(key)) {
      return Future<SeatInteractionResponse>.error(
        StateError('interaction $id is not awaiting a response for $seat'),
      );
    }
    final completer = Completer<SeatInteractionResponse>();
    _pending[key] = completer;
    return completer.future;
  }

  void respond(EventSeatRef seat, SeatInteractionResponse response) {
    final completer = _pending.remove((seat, response.interactionId));
    if (completer != null && !completer.isCompleted) {
      completer.complete(response);
    }
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    final completers = _pending.values.toList(growable: false);
    _pending.clear();
    _seen.clear();
    for (final completer in completers) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('interaction dispatcher closed before a response'),
        );
      }
    }
    unawaited(_requests.close());
  }

  void _onEvent(EventEnvelope envelope) {
    if (_closed) return;
    final resolved = switch (envelope.payload) {
      InteractionResolved(:final interactionId, :final response) => (
        interactionId: interactionId,
        response: response,
      ),
      _ => null,
    };
    if (resolved != null) {
      final key = (envelope.seat, resolved.interactionId);
      _seen.add(key);
      final completer = _pending.remove(key);
      if (completer != null && !completer.isCompleted) {
        completer.complete(
          resolved.response ??
              SeatInteractionResponse(
                interactionId: resolved.interactionId,
                payload: const {'cancelled': true},
              ),
        );
      }
      return;
    }
    switch (envelope.payload) {
      case TurnStarted() || TurnCompleted() || TurnCancelled() || TurnFailed():
      case SessionEnded():
        _resolveSeatInteractions(envelope.seat);
        return;
      default:
        break;
    }
    final interaction = switch (envelope.payload) {
      PermissionRequested(:final interaction) => interaction,
      QuestionRequested(:final interaction) => interaction,
      PlanRequested(:final interaction) => interaction,
      _ => null,
    };
    if (interaction == null) return;
    final key = (envelope.seat, interaction.id);
    if (!_seen.add(key)) return;
    _pending.putIfAbsent(key, () => Completer<SeatInteractionResponse>());
    _requests.add(
      InteractionRequest(seat: envelope.seat, interaction: interaction),
    );
  }

  void _resolveSeatInteractions(EventSeatRef seat) {
    for (final entry in _pending.entries.toList(growable: false)) {
      if (entry.key.$1 != seat) continue;
      _pending.remove(entry.key);
      _seen.add(entry.key);
      if (!entry.value.isCompleted) {
        entry.value.complete(
          SeatInteractionResponse(
            interactionId: entry.key.$2,
            payload: const {'cancelled': true},
          ),
        );
      }
    }
  }
}
