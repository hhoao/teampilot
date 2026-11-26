import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_event_decoder.dart';
import 'acp_protocol_config.dart';

/// Seat-facing side of one ACP session. Not exported from the package barrel.
final class AcpSeatChannel implements SeatChannel {
  AcpSeatChannel(this._byteChannel, this._config, this._context) {
    _controller = StreamController<SeatSignal>.broadcast(
      onListen: _onSignalsListen,
      onCancel: _onSignalsCancel,
    );
    _eventsController = StreamController<SeatContentEvent>.broadcast(
      onListen: _onEventsListen,
      onCancel: _onEventsCancel,
    );
  }

  final ByteChannel _byteChannel;
  final AcpProtocolConfig _config;
  final ProtocolSessionContext _context;

  late final StreamController<SeatSignal> _controller;
  late final StreamController<SeatContentEvent> _eventsController;
  late final acpd.ClientConnection _connection;
  String _sessionId = '';
  bool _closed = false;
  int _signalListenerCount = 0;
  int _eventListenerCount = 0;
  int _eventCursor = 0;
  final _pendingSignals = <SeatSignal>[];
  final _pendingEvents = <SeatContentEvent>[];
  final _toolSnapshots = <String, ToolCallSnapshot>{};
  final _nativeEventFingerprints = <String, String>{};
  final _nativeContentEvents = <String, SeatContentEvent>{};

  final _pendingInteractions = <String, Completer<SeatInteractionResponse>>{};
  final _promptHandles = <String, acpd.RequestHandle<acpd.PromptResponse>>{};
  final _acknowledgedDeliveries = <String>{};
  String? _activeDeliveryId;
  bool _discardContentAfterCancel = false;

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

  /// Starts the existing delivery control flow and decodes content for the
  /// active native session. Content is independent of whether a local prompt
  /// is currently active, so resumed-session updates are not discarded.
  void handleSessionUpdate(acpd.SessionUpdateNotification notification) {
    if (_closed ||
        _discardContentAfterCancel ||
        notification.sessionId != _sessionId) {
      return;
    }
    final deliveryId = _activeDeliveryId;
    if (deliveryId != null) {
      final handle = _promptHandles[deliveryId];
      if (handle != null) _ensureTurnStarted(deliveryId, handle);
    }

    _publishContent(notification);
  }

  void _publishContent(acpd.SessionUpdateNotification notification) {
    final patch = switch (notification.update) {
      acpd.ToolCallStatusUpdate(:final update) => update,
      _ => null,
    };
    final previousTool = patch == null
        ? null
        : _toolSnapshots[patch.toolCallId];
    final decoded = decodeAcpSessionUpdate(
      notification,
      previousTool: previousTool,
    );
    final nativeEventId = decoded.isEmpty ? null : decoded.single.nativeEventId;
    if (nativeEventId == null) {
      _acceptContent(patch, previousTool, decoded);
      return;
    }

    final fingerprint = jsonEncode(notification.toJson());
    final previousFingerprint = _nativeEventFingerprints[nativeEventId];
    if (previousFingerprint == fingerprint) {
      // Replay the original value so a duplicate patch cannot be merged against
      // newer tool state. Runtime ingress still owns durable idempotency.
      _emitContent(_nativeContentEvents[nativeEventId]!);
      return;
    }
    if (previousFingerprint != null) {
      // A conflicting reuse of a native id must reach runtime ingress for its
      // conflict check, but must not mutate the channel's merge baseline.
      _publishDecoded(decoded);
      return;
    }

    _acceptContent(patch, previousTool, decoded);
    _nativeEventFingerprints[nativeEventId] = fingerprint;
    _nativeContentEvents[nativeEventId] = decoded.single;
  }

  void _acceptContent(
    acpd.ToolCallUpdate? patch,
    ToolCallSnapshot? previousTool,
    List<SeatContentEvent> decoded,
  ) {
    if (patch != null) {
      _toolSnapshots[patch.toolCallId] = mergeAcpToolCallUpdate(
        patch,
        previous: previousTool,
      );
    }
    _rememberTools(decoded);
    _publishDecoded(decoded);
  }

  void _publishDecoded(List<SeatContentEvent> decoded) {
    for (final event in decoded) {
      _emitContent(_withSourceCursor(event));
    }
  }

  void _rememberTools(List<SeatContentEvent> decoded) {
    for (final event in decoded) {
      final payload = event.payload;
      if (payload is ToolStarted || payload is ToolUpdated) {
        final tool = payload is ToolStarted
            ? payload.tool
            : (payload as ToolUpdated).tool;
        _toolSnapshots[tool.id] = tool;
      }
    }
  }

  void _emitContent(SeatContentEvent event) {
    if (_closed || _eventsController.isClosed) return;
    if (_eventListenerCount > 0) {
      _eventsController.add(event);
    } else {
      _pendingEvents.add(event);
    }
  }

  SeatContentEvent _withSourceCursor(SeatContentEvent event) {
    if (event.nativeEventId != null) return event;
    return SeatContentEvent(
      payload: event.payload,
      sourceCursor: EventCursor(
        source: EventSource.acp,
        value: 'acp-${++_eventCursor}',
      ),
    );
  }

  void _onSignalsListen() {
    _signalListenerCount++;
    _flushPending(_pendingSignals, _controller);
  }

  void _onSignalsCancel() {
    _signalListenerCount--;
  }

  void _onEventsListen() {
    _eventListenerCount++;
    _flushPending(_pendingEvents, _eventsController);
  }

  void _onEventsCancel() {
    _eventListenerCount--;
  }

  static void _flushPending<T>(
    List<T> pending,
    StreamController<T> controller,
  ) {
    final events = List<T>.of(pending);
    pending.clear();
    for (final event in events) {
      if (!controller.isClosed) controller.add(event);
    }
  }

  void emit(SeatSignal signal) {
    if (_controller.isClosed) return;
    if (_signalListenerCount > 0) {
      _controller.add(signal);
    } else {
      _pendingSignals.add(signal);
    }
  }

  @override
  Stream<SeatSignal> get signals => _controller.stream;

  @override
  Stream<SeatContentEvent> get events => _eventsController.stream;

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
      timeout: _config.promptTimeout,
    );
    _promptHandles[submission.deliveryId] = handle;
    _activeDeliveryId = submission.deliveryId;
    _discardContentAfterCancel = false;
    // Acknowledgment and turn start are driven by the first real
    // session/update for this delivery (or by terminal completion below).
    // submit only reports that the request was handed to the transport.
    unawaited(_finishTurn(submission.deliveryId, handle));
    return SeatSubmissionResult(
      status: SeatSubmissionStatus.submitted,
      nativeRequestId: handle.id.toString(),
    );
  }

  void _ensureTurnStarted(
    String deliveryId,
    acpd.RequestHandle<acpd.PromptResponse> handle,
  ) {
    if (_acknowledgedDeliveries.contains(deliveryId)) return;
    _acknowledgedDeliveries.add(deliveryId);
    emit(
      PromptAcknowledgedSignal(
        deliveryId: deliveryId,
        nativeRequestId: handle.id.toString(),
      ),
    );
    emit(TurnStartedSignal(deliveryId: deliveryId));
  }

  Future<void> _finishTurn(
    String deliveryId,
    acpd.RequestHandle<acpd.PromptResponse> handle,
  ) async {
    late final SeatSignal terminal;
    AuthRequiredSignal? authRequired;
    try {
      final response = await handle.future;
      terminal = response.stopReason == acpd.StopReason.cancelled
          ? TurnCancelledSignal(deliveryId: deliveryId)
          : TurnCompletedSignal(deliveryId: deliveryId);
    } on acpd.RpcError catch (error) {
      if (error.code == acpd.ErrorCode.authRequired.code) {
        authRequired = AuthRequiredSignal(message: error.message);
        terminal = TurnFailedSignal(
          deliveryId: deliveryId,
          message: error.message,
        );
      } else if (error.code == acpd.ErrorCode.requestCancelled.code) {
        terminal = TurnCancelledSignal(deliveryId: deliveryId);
      } else {
        terminal = TurnFailedSignal(
          deliveryId: deliveryId,
          message: error.message,
        );
      }
    } on Object catch (error) {
      terminal = TurnFailedSignal(
        deliveryId: deliveryId,
        message: error.toString(),
      );
    }

    // No session/update arrived: acknowledge and start immediately before
    // the terminal signal so the runtime never sees a completion it did not
    // start.
    _ensureTurnStarted(deliveryId, handle);
    if (terminal is TurnCancelledSignal && _activeDeliveryId == deliveryId) {
      _discardContentAfterCancel = true;
    }
    if (authRequired != null) emit(authRequired);
    emit(terminal);
    // A permission may still be held when the turn ends; never leave the seat
    // UI or the ACP agent blocked on it.
    _cancelPendingInteractions();
    _promptHandles.remove(deliveryId);
    _acknowledgedDeliveries.remove(deliveryId);
    if (_activeDeliveryId == deliveryId) _activeDeliveryId = null;
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    final handle = _promptHandles.remove(request.deliveryId);
    if (handle == null) return;
    _discardContentAfterCancel = true;
    // Resolve held permissions first so both the UI and the agent unblock
    // even when the agent ignores session/cancel.
    _cancelPendingInteractions();
    handle.cancel();
    if (_activeDeliveryId == request.deliveryId && _sessionId.isNotEmpty) {
      _connection.client.cancel(_sessionId);
    }
  }

  @override
  Future<void> respond(SeatInteractionResponse response) async {
    _resolveInteraction(response.interactionId, response);
  }

  void _resolveInteraction(
    String interactionId,
    SeatInteractionResponse response,
  ) {
    final completer = _pendingInteractions.remove(interactionId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(response);
    emit(
      InteractionResolvedSignal(
        interactionId: interactionId,
        response: response,
      ),
    );
  }

  /// Completes every held permission as cancelled and publishes the matching
  /// resolved signals. This is shared by cancel, terminal turn signals and
  /// close so no path can strand a pending interaction.
  void _cancelPendingInteractions() {
    for (final interactionId in List<String>.of(_pendingInteractions.keys)) {
      _resolveInteraction(
        interactionId,
        SeatInteractionResponse(
          interactionId: interactionId,
          payload: const <String, Object?>{'cancelled': true},
        ),
      );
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
    _cancelPendingInteractions();
    for (final handle in _promptHandles.values) {
      handle.cancel();
    }
    _promptHandles.clear();
    _acknowledgedDeliveries.clear();
    _activeDeliveryId = null;
    _toolSnapshots.clear();
    _nativeEventFingerprints.clear();
    _nativeContentEvents.clear();
    try {
      await _connection.close();
    } finally {
      unawaited(_controller.close());
      unawaited(_eventsController.close());
    }
  }
}
