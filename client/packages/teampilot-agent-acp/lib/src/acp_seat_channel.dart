import 'dart:async';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_protocol_config.dart';

/// Seat-facing side of one ACP session. Not exported from the package barrel.
final class AcpSeatChannel implements SeatChannel {
  AcpSeatChannel(this._byteChannel, this._config, this._context) {
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: () {
        _hasListener = true;
        final pending = List<SeatSignal>.of(_pendingSignals);
        _pendingSignals.clear();
        for (final signal in pending) {
          if (!_controller.isClosed) _controller.add(signal);
        }
      },
    );
  }

  final ByteChannel _byteChannel;
  final AcpProtocolConfig _config;
  final ProtocolSessionContext _context;

  late final StreamController<SeatSignal> _controller;
  late final acpd.ClientConnection _connection;
  String _sessionId = '';
  bool _closed = false;
  bool _hasListener = false;
  final _pendingSignals = <SeatSignal>[];

  final _pendingInteractions = <String, Completer<SeatInteractionResponse>>{};
  final _promptHandles = <String, acpd.RequestHandle<acpd.PromptResponse>>{};

  void attachConnection(acpd.ClientConnection connection) {
    _connection = connection;
    unawaited(
      connection.closed.then((_) {
        if (!_closed) {
          emit(const ConnectionLostSignal(message: 'ACP connection closed'));
        }
      }, onError: (Object _) {}),
    );
    unawaited(
      _byteChannel.exitCode.then((_) {
        if (!_closed) emit(const SeatClosedSignal());
      }, onError: (Object _) {}),
    );
  }

  void markReady(String sessionId) {
    _sessionId = sessionId;
    emit(SeatReadySignal(nativeSessionId: sessionId));
  }

  void emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_hasListener) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  @override
  Future<SeatSubmissionResult> submit(SeatSubmission submission) async {
    if (_sessionId.isEmpty) {
      return const SeatSubmissionResult(
        status: SeatSubmissionStatus.failed,
        message: 'ACP session is not open',
      );
    }
    final handle = _connection.client.promptCancellable(
      acpd.PromptRequest.text(_sessionId, submission.text),
      timeout: _config.requestTimeout,
    );
    _promptHandles[submission.deliveryId] = handle;
    emit(
      PromptAcknowledgedSignal(
        deliveryId: submission.deliveryId,
        nativeRequestId: handle.id.toString(),
      ),
    );
    emit(TurnStartedSignal(deliveryId: submission.deliveryId));
    unawaited(_finishTurn(submission.deliveryId, handle));
    return SeatSubmissionResult(
      status: SeatSubmissionStatus.submitted,
      nativeRequestId: handle.id.toString(),
    );
  }

  Future<void> _finishTurn(
    String deliveryId,
    acpd.RequestHandle<acpd.PromptResponse> handle,
  ) async {
    try {
      final response = await handle.future;
      if (response.stopReason == acpd.StopReason.cancelled) {
        emit(TurnCancelledSignal(deliveryId: deliveryId));
      } else {
        emit(TurnCompletedSignal(deliveryId: deliveryId));
      }
    } on acpd.RpcError catch (error) {
      if (error.code == acpd.ErrorCode.authRequired.code) {
        emit(AuthRequiredSignal(message: error.message));
        emit(TurnFailedSignal(deliveryId: deliveryId, message: error.message));
      } else if (error.code == acpd.ErrorCode.requestCancelled.code) {
        emit(TurnCancelledSignal(deliveryId: deliveryId));
      } else {
        emit(TurnFailedSignal(deliveryId: deliveryId, message: error.message));
      }
    } on Object catch (error) {
      emit(TurnFailedSignal(deliveryId: deliveryId, message: error.toString()));
    } finally {
      _promptHandles.remove(deliveryId);
    }
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    _promptHandles.remove(request.deliveryId)?.cancel();
    if (_sessionId.isNotEmpty) _connection.client.cancel(_sessionId);
  }

  @override
  Future<void> respond(SeatInteractionResponse response) async {
    final completer = _pendingInteractions.remove(response.interactionId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(response);
    }
  }

  Future<acpd.RequestPermissionResponse> handlePermission(
    acpd.RequestPermissionRequest request,
  ) async {
    final toolCallId = request.toolCall.toolCallId;
    if (_context.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      final optionId = _firstOption(
        request.options,
        acpd.PermissionOptionKind.allowOnce,
      );
      if (optionId == null) {
        return const acpd.RequestPermissionResponse(
          outcome: acpd.PermissionCancelled(),
        );
      }
      return acpd.RequestPermissionResponse(
        outcome: acpd.PermissionSelected(optionId: optionId),
      );
    }

    final completer = Completer<SeatInteractionResponse>();
    _pendingInteractions[toolCallId] = completer;
    emit(
      InteractionRequestedSignal(
        SeatInteraction(
          id: toolCallId,
          kind: SeatInteractionKind.permission,
          title: request.toolCall.title ?? toolCallId,
          options: [
            for (final option in request.options)
              SeatInteractionOption(
                id: option.optionId,
                label: option.name,
                kind: switch (option.kind) {
                  acpd.PermissionOptionKind.allowOnce =>
                    SeatInteractionOptionKind.allowOnce,
                  acpd.PermissionOptionKind.allowAlways =>
                    SeatInteractionOptionKind.allowAlways,
                  acpd.PermissionOptionKind.rejectOnce =>
                    SeatInteractionOptionKind.rejectOnce,
                  acpd.PermissionOptionKind.rejectAlways =>
                    SeatInteractionOptionKind.rejectAlways,
                },
              ),
          ],
          payload: {'sessionId': request.sessionId},
        ),
      ),
    );
    try {
      final reply = await completer.future;
      final optionId = reply.payload['optionId'];
      if (optionId is String && optionId.isNotEmpty) {
        return acpd.RequestPermissionResponse(
          outcome: acpd.PermissionSelected(optionId: optionId),
        );
      }
      return const acpd.RequestPermissionResponse(
        outcome: acpd.PermissionCancelled(),
      );
    } on Object {
      return const acpd.RequestPermissionResponse(
        outcome: acpd.PermissionCancelled(),
      );
    } finally {
      _pendingInteractions.remove(toolCallId);
      emit(InteractionResolvedSignal(interactionId: toolCallId));
    }
  }

  static String? _firstOption(
    List<acpd.PermissionOption> options,
    acpd.PermissionOptionKind kind,
  ) {
    for (final option in options) {
      if (option.kind == kind) return option.optionId;
    }
    return null;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final completer in _pendingInteractions.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('ACP seat closed'));
      }
    }
    _pendingInteractions.clear();
    for (final handle in _promptHandles.values) {
      handle.cancel();
    }
    _promptHandles.clear();
    await _connection.close();
    await _controller.close();
  }
}
