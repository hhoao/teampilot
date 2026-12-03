part of 'acp_seat_channel.dart';

extension AcpSeatChannelSubagentRfd on AcpSeatChannel {
  @internal
  void handleRawSessionUpdate(Map<String, Object?> params) {
    if (_closed) return;
    final sessionId = params['sessionId'];
    final update = params['update'];
    if (update is! Map) return;
    final decoded = Map<String, Object?>.from(update);
    final isParent = sessionId == _sessionId;
    final isChild =
        sessionId is String && _subagentSessionIds.contains(sessionId);
    if (!isParent && !isChild) return;

    final Map<String, Object?>? private;
    if (isParent) {
      private =
          _config.translatePrivateSessionUpdate?.call(decoded) ??
          _rfdSubagentUpdate(decoded);
    } else {
      private = _rfdChildStateUpdate(sessionId as String, decoded);
    }
    if (private != null) {
      if (_suppressBootstrapUpdates && _historyBuffer == null) return;
      if (_discardContentAfterCancel) return;
      _publishDecoded([
        SeatContentEvent(
          payload: ClientNotification(
            method: 'session/update',
            params: private,
          ),
        ),
      ], collecting: _historyBuffer != null);
      return;
    }
    if (!isParent) return;

    final reason = _config.translateOutOfTurnRunEnd?.call(decoded);
    if (reason == null || _discardContentAfterCancel) return;
    _emitContent(
      _withSourceCursor(
        SeatContentEvent(payload: OutOfTurnRunEnded(reason: reason)),
      ),
    );
  }

  /// Whether the client advertised the subagents RFD at `initialize`. The RFD
  /// places `subagents` beside `fs`/`terminal` on `clientCapabilities`.
  bool get _advertisedSubagents =>
      _config.clientCapabilitiesExtensions.containsKey('subagents');

  /// Translates an RFD `subagent_update` snapshot into TeamPilot's private
  /// child-session dialect. The frame is announced on the parent's stream and
  /// carries the child's own `sessionId`; remember it so the child's later
  /// `state_update` can be routed here too.
  Map<String, Object?>? _rfdSubagentUpdate(Map<String, Object?> update) {
    if (update['sessionUpdate'] != 'subagent_update') return null;
    if (!_advertisedSubagents) return null;
    final sessionId = _rfdText(update['sessionId']);
    if (sessionId == null) return null;
    final known = _subagentSessionIds.contains(sessionId);
    // Recorded before the bootstrap/cancel publish suppression below on
    // purpose: routing only needs to know the child exists.
    _subagentSessionIds.add(sessionId);
    final state = _rfdTerminalState(update);
    // `state: null` clears the parent's snapshot during replay: for a child we
    // already announced that is neither a new spawn nor a termination.
    if (state == null && known) return null;
    return {
      'sessionUpdate': state == null
          ? 'subagent_spawned'
          : 'subagent_state_update',
      'subagentSessionId': sessionId,
      if (_rfdText(update['title']) case final title?) 'name': title,
      if (_rfdText(update['description']) case final task?) 'task': task,
      if (state != null) 'state': state,
    };
  }

  /// A child-stream frame. Only `state_update` is surfaced; the child's text,
  /// thinking and tool calls belong to its side transcript.
  Map<String, Object?>? _rfdChildStateUpdate(
    String sessionId,
    Map<String, Object?> update,
  ) {
    final kind = update['sessionUpdate'];
    if (kind == 'subagent_update') return _rfdSubagentUpdate(update);
    if (kind != 'state_update') return null;
    final state = _rfdTerminalState(update);
    if (state == null) return null;
    return {
      'sessionUpdate': 'subagent_state_update',
      'subagentSessionId': sessionId,
      'state': state,
    };
  }

  /// Maps an RFD state snapshot to the dialect's terminal state, or null while
  /// the child is still running or the snapshot is cleared (replay).
  ///
  /// v1 nests the snapshot as `{"state": {"state": "idle", "stopReason": …}}`;
  /// v2 child `state_update` flattens it to `{"state": "idle", "stopReason": …}`.
  String? _rfdTerminalState(Map<String, Object?> update) {
    final raw = update['state'];
    final String? state;
    Object? stopReason;
    if (raw is String) {
      state = raw;
      stopReason = update['stopReason'];
      if (update['error'] != null) stopReason ??= 'error';
    } else if (raw is Map) {
      state = _rfdText(raw['state']);
      stopReason = raw['stopReason'];
      if (raw['error'] != null) stopReason ??= 'error';
    } else {
      return null;
    }
    switch (state) {
      case 'running' || null:
        return null;
      case 'cancelled' || 'disconnected':
        return state;
      case 'idle':
        return switch (stopReason) {
          'cancelled' => 'cancelled',
          'error' => 'failed',
          _ => 'completed',
        };
      default:
        return null;
    }
  }
}

String? _rfdText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
