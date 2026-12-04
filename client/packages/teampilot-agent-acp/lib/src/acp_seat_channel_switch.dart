part of 'acp_seat_channel.dart';

extension AcpSeatChannelSwitch on AcpSeatChannel {
  /// Whether this channel can load a different session on its live agent.
  ///
  /// Cheap and side-effect free: it only reads the negotiated `loadSession`
  /// capability and the protocol config, so a rewind can decide the order
  /// before touching the work tree.
  bool get canSwitchSession =>
      !_closed && _loadHistorySupported && _config.supportsInPlaceSessionLoad;

  /// Rebinds this channel to a different session on the same live agent.
  ///
  /// Rewind version switching restores the seat work tree to another branch and
  /// needs the agent on that branch's own session. A full relaunch pays for a
  /// new `initialize` (~3s); `session/load` on the open connection costs
  /// milliseconds and the agent accepts a different id when
  /// [AcpProtocolConfig.supportsInPlaceSessionLoad] is true.
  ///
  /// The replay is returned instead of published so the caller can replace its
  /// transcript atomically, and the channel re-marks ready so the seat binding
  /// follows the new native session id. The caller must be idle: a prompt in
  /// flight has no defined session after the switch.
  ///
  /// Throws [StateError] when the agent cannot switch sessions in place, a
  /// history load or prompt is already running, or the channel is closed.
  Future<List<SeatContentEvent>> switchSession(
    String sessionId, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_closed) {
      throw StateError('Cannot switch sessions on a closed ACP channel.');
    }
    if (sessionId.isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'must not be empty');
    }
    if (!canSwitchSession) {
      throw StateError('The ACP agent cannot switch sessions in place.');
    }
    if (_promptHandles.isNotEmpty) {
      throw StateError(
        'Cannot switch ACP sessions while a prompt turn is in flight.',
      );
    }
    if (_historyBuffer != null) {
      throw StateError(
        'Cannot switch ACP sessions while a history load is running.',
      );
    }
    final previousId = _sessionId;
    // Accept the replay under the target id before the request is sent: the
    // agent streams `session/update` notifications ahead of the response.
    _sessionId = sessionId;
    _suppressBootstrapUpdates = false;
    _replayMarkerWindow = null;
    _discardContentAfterCancel = false;
    _activeDeliveryId = null;
    _bootstrapUpdates.clear();
    _toolSnapshots.clear();
    _nativeEventFingerprints.clear();
    _nativeContentEvents.clear();
    // A previous session's children must not stay routable on the new one.
    _subagentSessionIds.clear();
    _historyToolSnapshots.clear();
    final buffer = <SeatContentEvent>[];
    _historyBuffer = buffer;
    try {
      final response = await _connection.client.loadSession(
        acpd.LoadSessionRequest(
          sessionId: sessionId,
          cwd: _config.sessionCwd,
          additionalDirectories: _config.additionalDirectories,
          mcpServers: _config.mcpServers,
          meta: _config.sessionMeta,
        ),
        timeout: timeout,
      );
      if (_closed) {
        throw StateError('ACP channel closed during the session switch.');
      }
      markReady(sessionId, configOptions: response.configOptions);
      return List<SeatContentEvent>.unmodifiable(buffer);
    } on Object {
      // Leave the channel bound to the session it actually had; the caller
      // falls back to a relaunch, which replaces this channel entirely.
      _sessionId = previousId;
      rethrow;
    } finally {
      _historyBuffer = null;
      _historyToolSnapshots.clear();
    }
  }
}
