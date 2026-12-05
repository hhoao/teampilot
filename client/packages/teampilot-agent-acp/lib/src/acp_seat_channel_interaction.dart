part of 'acp_seat_channel.dart';

/// Client-request holds: an agent-initiated interaction the channel forwards to
/// the UI and later resolves from [AcpSeatChannel.respond], a cancel, a timeout
/// or [AcpSeatChannel.close].
extension AcpSeatChannelInteraction on AcpSeatChannel {
  @internal
  Future<Object?> handleClientRequest(String method, Object? params) async {
    final decoder = _config.decodeClientRequest;
    final interaction = params is Map && decoder != null
        ? decoder(method, Map<String, Object?>.from(params))
        : null;
    final fallback =
        _config.encodeClientRequestCancelled?.call() ??
        const {
          'outcome': {'outcome': 'cancelled'},
        };
    if (_closed || interaction == null || _sessionId.isEmpty) return fallback;
    final completer = Completer<SeatInteractionResponse>();
    final timer = Timer(
      _config.permissionTimeout,
      () => _resolveClientHold(
        interaction.id,
        _cancelledResponse(interaction.id),
      ),
    );
    _clientHolds[interaction.id] = _PendingClientHold(
      method: method,
      interaction: interaction,
      completer: completer,
      timer: timer,
    );
    emit(InteractionRequestedSignal(interaction));
    try {
      final response = await completer.future;
      final encoder = _config.encodeClientRequestResponse;
      return encoder?.call(method, interaction, response) ?? fallback;
    } on Object {
      return fallback;
    } finally {
      timer.cancel();
      _clientHolds.remove(interaction.id);
    }
  }

  void _resolveClientHold(String id, SeatInteractionResponse response) {
    final hold = _clientHolds.remove(id);
    if (hold == null || hold.completer.isCompleted) return;
    hold.timer.cancel();
    hold.completer.complete(response);
    emit(InteractionResolvedSignal(interactionId: id, response: response));
  }
}

final class _PendingClientHold {
  _PendingClientHold({
    required this.method,
    required this.interaction,
    required this.completer,
    required this.timer,
  });

  final String method;
  final SeatInteraction interaction;
  final Completer<SeatInteractionResponse> completer;
  final Timer timer;
}

SeatInteractionResponse _cancelledResponse(String id) =>
    SeatInteractionResponse(
      interactionId: id,
      payload: const {'cancelled': true},
    );
