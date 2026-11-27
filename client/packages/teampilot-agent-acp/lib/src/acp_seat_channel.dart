import 'dart:async';
import 'dart:convert';

import 'package:acpd/acpd.dart' as acpd;
import 'package:meta/meta.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'acp_auth.dart';
import 'acp_event_decoder.dart';
import 'acp_permission.dart';
import 'acp_protocol_config.dart';

/// Seat-facing side of one ACP session, including protocol-neutral session
/// metadata and explicit history reconciliation.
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
    _authController = StreamController<AcpAuthStatus>.broadcast();
    _permissions = AcpPermissionManager(
      securityPolicy: _context.securityPolicy,
      timeout: _config.permissionTimeout,
      sessionId: () => _sessionId,
      isClosed: () => _closed,
      emit: emit,
    );
  }

  final ByteChannel _byteChannel;
  final AcpProtocolConfig _config;
  final ProtocolSessionContext _context;

  late final StreamController<SeatSignal> _controller;
  late final StreamController<SeatContentEvent> _eventsController;
  late final StreamController<AcpAuthStatus> _authController;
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

  late final AcpPermissionManager _permissions;
  final _promptHandles = <String, acpd.RequestHandle<acpd.PromptResponse>>{};
  final _acknowledgedDeliveries = <String>{};
  final _finishedDeliveries = <String>{};
  final _cancelTimers = <String, Timer>{};
  final _clientHolds = <String, _PendingClientHold>{};
  final _bootstrapUpdates = <acpd.SessionUpdateNotification>[];
  final _historyToolSnapshots = <String, ToolCallSnapshot>{};
  List<SeatContentEvent>? _historyBuffer;
  List<ConfigOptionSnapshot> _configOptions = const [];
  List<AvailableCommandSnapshot> _availableCommands = const [];
  AcpAuthStatus? _authStatus;
  String? _activeDeliveryId;
  bool _discardContentAfterCancel = false;
  bool _suppressBootstrapUpdates = false;
  bool _loadHistorySupported = false;

  /// Latest configuration options exactly as mapped by the event decoder.
  List<ConfigOptionSnapshot> get configOptions => _configOptions;

  /// The advertised model selector, or null when the agent has none.
  ConfigOptionSnapshot? get modelState => _modelConfigOption(_configOptions);

  /// Last non-empty command list advertised by the agent.
  List<AvailableCommandSnapshot> get availableCommands => _availableCommands;

  /// Applies [policy] to permission requests that arrive after this call.
  void setPermissionPolicy(LaunchSecurityPolicy policy) {
    _permissions.setSecurityPolicy(policy);
  }

  /// Complete raw auth state, retained across the handshake/session boundary.
  AcpAuthStatus? get lastAuthStatus => _authStatus;

  Stream<AcpAuthStatus> get authStatusChanges => _authController.stream;

  Future<int> get processExitCode => _byteChannel.exitCode;

  /// Convenience accessor for the latest auth label/message.
  String? get lastAuthMessage => _authStatus?.message;

  /// Full latest `_auth/status_update` params, including unknown fields.
  Object? get lastAuthNotificationPayload => _authStatus?.payload;

  @internal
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

  @internal
  void setLoadHistorySupported(bool supported) {
    _loadHistorySupported = supported;
  }

  /// Binds load/resume before the request is sent so bootstrap replay can be
  /// recognized even though the session is not ready yet.
  @internal
  void prepareSession(
    String sessionId, {
    required bool suppressBootstrapUpdates,
  }) {
    _sessionId = sessionId;
    _suppressBootstrapUpdates = suppressBootstrapUpdates;
  }

  @internal
  void markReady(
    String sessionId, {
    List<acpd.SessionConfigOption> configOptions = const [],
  }) {
    _sessionId = sessionId;
    _applyConfigOptions(configOptions);
    emit(SeatReadySignal(nativeSessionId: sessionId));
    final early = List<acpd.SessionUpdateNotification>.of(_bootstrapUpdates);
    _bootstrapUpdates.clear();
    for (final notification in early) {
      if (notification.sessionId == sessionId) {
        handleSessionUpdate(notification);
      }
    }
  }

  /// Switches the advertised model selector through ACP and applies the
  /// authoritative option list returned by the agent.
  Future<void> setModel(
    String modelId, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final model = modelState;
    if (_closed || _sessionId.isEmpty) {
      throw StateError('Cannot switch model without an open ACP session.');
    }
    if (model == null) {
      throw StateError('The ACP agent does not advertise a model option.');
    }
    if (!model.options.any((option) => option.value == modelId)) {
      throw ArgumentError.value(
        modelId,
        'modelId',
        'is not an advertised model',
      );
    }
    final response = await _connection.client.setSessionConfigOption(
      acpd.SetValueIdConfigOption(
        sessionId: _sessionId,
        configId: model.id,
        value: modelId,
      ),
      timeout: timeout,
    );
    _applyConfigOptions(response.configOptions);
  }

  void _applyConfigOptions(List<acpd.SessionConfigOption> options) {
    final previous = _configOptions;
    _configOptions = List<ConfigOptionSnapshot>.unmodifiable(
      decodeAcpConfigOptions(options),
    );
    if (previous != _configOptions &&
        (_configOptions.isNotEmpty || previous.isNotEmpty)) {
      _emitContent(
        _withSourceCursor(
          SeatContentEvent(payload: ConfigOptionsUpdated(_configOptions)),
        ),
      );
    }
  }

  static ConfigOptionSnapshot? _modelConfigOption(
    Iterable<ConfigOptionSnapshot> options,
  ) {
    for (final option in options) {
      if (option.type == 'select' &&
          option.options.isNotEmpty &&
          (option.category == 'model' || option.id.toLowerCase() == 'model')) {
        return option;
      }
    }
    return null;
  }

  /// Replays session/load into a returned transcript without publishing its
  /// content events. Config and command metadata remain live.
  Future<List<SeatContentEvent>> loadHistory({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_closed ||
        _sessionId.isEmpty ||
        !_loadHistorySupported ||
        !_config.supportsInPlaceSessionLoad) {
      return const [];
    }
    if (_promptHandles.isNotEmpty) {
      throw StateError(
        'Cannot load ACP history while a prompt turn is in flight.',
      );
    }
    if (_historyBuffer != null) return const [];
    final buffer = <SeatContentEvent>[];
    _historyBuffer = buffer;
    _historyToolSnapshots.clear();
    try {
      final response = await _connection.client.loadSession(
        acpd.LoadSessionRequest(
          sessionId: _sessionId,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: timeout,
      );
      if (!_closed) _applyConfigOptions(response.configOptions);
      return List<SeatContentEvent>.unmodifiable(buffer);
    } finally {
      _historyBuffer = null;
      _historyToolSnapshots.clear();
    }
  }

  /// Retains raw auth before or after session binding. Status notifications are
  /// reporting-only; actual auth_required RPC failures drive recovery.
  @internal
  void handleAuthNotification(Object? params) {
    if (_closed) return;
    final status = parseAcpAuthStatus(params);
    if (status == null) return;
    _authStatus = status;
    if (!_authController.isClosed) _authController.add(status);
  }

  @internal
  void handleSessionUpdate(acpd.SessionUpdateNotification notification) {
    if (_closed) return;
    if (notification.sessionId != _sessionId) {
      if (_sessionId.isEmpty) _bootstrapUpdates.add(notification);
      return;
    }
    final collecting = _historyBuffer != null;
    final metadata = _isMetadataUpdate(notification.update);
    if (_suppressBootstrapUpdates && !collecting && !metadata) return;
    if (!collecting && _discardContentAfterCancel) return;
    if (collecting && notification.update is acpd.ConfigOptionSessionUpdate) {
      _applyConfigOptions(
        (notification.update as acpd.ConfigOptionSessionUpdate).configOptions,
      );
      return;
    }
    final deliveryId = _activeDeliveryId;
    if (!collecting && deliveryId != null) {
      final handle = _promptHandles[deliveryId];
      if (handle != null) _ensureTurnStarted(deliveryId, handle);
    }

    _publishContent(notification);
  }

  static bool _isMetadataUpdate(acpd.SessionUpdate update) =>
      update is acpd.ConfigOptionSessionUpdate ||
      update is acpd.AvailableCommandsSessionUpdate ||
      update is acpd.CurrentModeSessionUpdate ||
      update is acpd.SessionInfoSessionUpdate;

  @internal
  void handleRawSessionUpdate(Map<String, Object?> params) {
    if (_closed || params['sessionId'] != _sessionId) return;
    final update = params['update'];
    if (update is! Map) return;
    final reason = _config.translateOutOfTurnRunEnd?.call(
      Map<String, Object?>.from(update),
    );
    if (reason == null || _discardContentAfterCancel) return;
    _emitContent(
      _withSourceCursor(
        SeatContentEvent(payload: OutOfTurnRunEnded(reason: reason)),
      ),
    );
  }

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

  @internal
  void handleClientNotification(String method, Object? params) {
    if (_closed || _discardContentAfterCancel || params is! Map) return;
    final events = _config.decodeClientNotification?.call(
      method,
      Map<String, Object?>.from(params),
    );
    if (events != null) _publishDecoded(events);
  }

  @internal
  Object? handleClientNotificationRequest(String method, Object? params) {
    if (params is Map) handleClientNotification(method, params);
    return _config.encodeClientNotificationAck?.call(
          method,
          params is Map ? Map<String, Object?>.from(params) : const {},
        ) ??
        const {
          'outcome': {'outcome': 'cancelled'},
        };
  }

  void _publishContent(acpd.SessionUpdateNotification notification) {
    final collecting = _historyBuffer != null;
    final patch = switch (notification.update) {
      acpd.ToolCallStatusUpdate(:final update) => update,
      _ => null,
    };
    final snapshots = collecting ? _historyToolSnapshots : _toolSnapshots;
    final previousTool = patch == null ? null : snapshots[patch.toolCallId];
    final decoded = decodeAcpSessionUpdate(
      notification,
      previousTool: previousTool,
    );
    final nativeEventId = decoded.isEmpty ? null : decoded.single.nativeEventId;
    if (collecting || nativeEventId == null) {
      _acceptContent(patch, previousTool, decoded, collecting: collecting);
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
    List<SeatContentEvent> decoded, {
    bool collecting = false,
  }) {
    if (patch != null) {
      final snapshots = collecting ? _historyToolSnapshots : _toolSnapshots;
      snapshots[patch.toolCallId] = mergeAcpToolCallUpdate(
        patch,
        previous: previousTool,
      );
    }
    if (!collecting) _rememberTools(decoded);
    for (final event in decoded) {
      final payload = event.payload;
      if (payload is ConfigOptionsUpdated) _configOptions = payload.options;
      if (payload is AvailableCommandsUpdated && payload.commands.isNotEmpty) {
        _availableCommands = payload.commands;
      }
    }
    _publishDecoded(decoded, collecting: collecting);
  }

  void _publishDecoded(
    List<SeatContentEvent> decoded, {
    bool collecting = false,
  }) {
    final metadata = decoded.every(
      (event) =>
          event.payload is ConfigOptionsUpdated ||
          event.payload is AvailableCommandsUpdated ||
          event.payload is CurrentModeUpdated ||
          event.payload is SessionInfoUpdated,
    );
    for (final event in decoded) {
      final sourced = _withSourceCursor(event);
      if (collecting && !metadata) {
        _historyBuffer?.add(sourced);
      } else {
        _emitContent(sourced);
      }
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
    _suppressBootstrapUpdates = false;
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
    if (_finishedDeliveries.contains(deliveryId)) return;
    late final SeatSignal terminal;
    AuthRequiredSignal? authRequired;
    try {
      final response = await handle.future;
      final metaError = _config.translateStopMeta?.call(
        response.stopReason.toJson(),
        response.meta,
      );
      terminal = metaError != null
          ? TurnFailedSignal(deliveryId: deliveryId, message: metaError)
          : response.stopReason == acpd.StopReason.cancelled
          ? TurnCancelledSignal(deliveryId: deliveryId)
          : TurnCompletedSignal(
              deliveryId: deliveryId,
              stopReason: response.stopReason.toJson(),
            );
    } on acpd.RpcError catch (error) {
      if (error.code == acpd.ErrorCode.authRequired.code) {
        authRequired = AuthRequiredSignal(message: error.message);
        final translated = _config.translateStopError?.call(
          error,
          suppressAbort: _discardContentAfterCancel,
        );
        terminal = translated == '__acp_stop_cancelled__'
            ? TurnCancelledSignal(deliveryId: deliveryId)
            : TurnFailedSignal(
                deliveryId: deliveryId,
                message: translated ?? error.message,
              );
      } else if (error.code == acpd.ErrorCode.requestCancelled.code) {
        terminal = TurnCancelledSignal(deliveryId: deliveryId);
      } else {
        final translated = _config.translateStopError?.call(
          error,
          suppressAbort: _discardContentAfterCancel,
        );
        terminal = translated == '__acp_stop_cancelled__'
            ? TurnCancelledSignal(deliveryId: deliveryId)
            : TurnFailedSignal(
                deliveryId: deliveryId,
                message: translated ?? error.message,
              );
      }
    } on Object catch (error) {
      terminal = TurnFailedSignal(
        deliveryId: deliveryId,
        message: error.toString(),
      );
    }

    if (authRequired == null &&
        terminal is TurnFailedSignal &&
        (_config.isAuthRequiredStop?.call(terminal.message) ?? false)) {
      authRequired = const AuthRequiredSignal(
        message: 'ACP authentication required',
      );
    }

    // No session/update arrived: acknowledge and start immediately before
    // the terminal signal so the runtime never sees a completion it did not
    // start.
    _finishedDeliveries.add(deliveryId);
    _cancelTimers.remove(deliveryId)?.cancel();
    _ensureTurnStarted(deliveryId, handle);
    if (terminal is TurnCancelledSignal && _activeDeliveryId == deliveryId) {
      _discardContentAfterCancel = true;
    }
    if (authRequired != null) emit(authRequired);
    emit(terminal);
    // A permission may still be held when the turn ends; never leave the seat
    // UI or the ACP agent blocked on it.
    _permissions.cancelAll();
    _promptHandles.remove(deliveryId);
    _acknowledgedDeliveries.remove(deliveryId);
    if (_activeDeliveryId == deliveryId) _activeDeliveryId = null;
  }

  @override
  Future<void> cancel(SeatCancelRequest request) async {
    final handle = _promptHandles[request.deliveryId];
    if (handle == null || _cancelTimers.containsKey(request.deliveryId)) return;
    _discardContentAfterCancel = true;
    _permissions.cancelAll();
    _resolveClientHold(
      request.deliveryId,
      _cancelledResponse(request.deliveryId),
    );
    if (_activeDeliveryId == request.deliveryId && _sessionId.isNotEmpty) {
      _connection.client.cancel(_sessionId);
    }
    _cancelTimers[request.deliveryId] = Timer(_config.cancelStopGrace, () {
      _cancelTimers.remove(request.deliveryId);
      if (!_finishedDeliveries.contains(request.deliveryId)) handle.cancel();
    });
  }

  @override
  Future<void> respond(SeatInteractionResponse response) async {
    if (_clientHolds.containsKey(response.interactionId)) {
      _resolveClientHold(response.interactionId, response);
    } else {
      _permissions.resolve(response.interactionId, response);
    }
  }

  @internal
  Future<Object?> handlePermission(Object? params) =>
      _permissions.handle(params);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _permissions.cancelAll();
    for (final timer in _cancelTimers.values) {
      timer.cancel();
    }
    _cancelTimers.clear();
    for (final id in List<String>.of(_clientHolds.keys)) {
      _resolveClientHold(id, _cancelledResponse(id));
    }
    for (final handle in _promptHandles.values) {
      handle.cancel();
    }
    _promptHandles.clear();
    _acknowledgedDeliveries.clear();
    _finishedDeliveries.clear();
    _activeDeliveryId = null;
    _toolSnapshots.clear();
    _nativeEventFingerprints.clear();
    _nativeContentEvents.clear();
    _bootstrapUpdates.clear();
    _historyToolSnapshots.clear();
    _historyBuffer = null;
    try {
      await _connection.close();
    } finally {
      unawaited(_controller.close());
      unawaited(_eventsController.close());
      unawaited(_authController.close());
    }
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
