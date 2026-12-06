part of 'acp_seat_channel.dart';

/// Operating-mode support: `session/set_mode` and the mode state carried by
/// `session/new`, `session/load` and `session/resume`.
extension AcpSeatChannelModes on AcpSeatChannel {
  /// Switches the open session to [modeId] through `session/set_mode`.
  ///
  /// The RPC answers with an empty body, so the new id is applied locally; a
  /// later `current_mode_update` from the agent stays authoritative.
  Future<void> setMode(
    String modeId, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final modes = _modeState;
    if (_closed || _sessionId.isEmpty) {
      throw StateError('Cannot switch mode without an open ACP session.');
    }
    if (modes == null || modes.availableModes.isEmpty) {
      throw StateError('The ACP agent does not advertise session modes.');
    }
    if (!modes.availableModes.any((mode) => mode.id == modeId)) {
      throw ArgumentError.value(modeId, 'modeId', 'is not an advertised mode');
    }
    await _connection.client.setSessionMode(
      acpd.SetSessionModeRequest(sessionId: _sessionId, modeId: modeId),
      timeout: timeout,
    );
    _setCurrentMode(modeId);
  }

  /// Applies the mode state returned by the session-opening request.
  ///
  /// Null keeps the last known state: a response that omits `modes` says
  /// nothing about them, and some agents only advertise the list once.
  void _applyModes(acpd.SessionModeState? modes) {
    if (modes == null) return;
    _modeState = modes;
    // Two or more modes mean the agent owns the permission decision (Claude
    // lists its permission modes here). A single mode is not a choice, so the
    // launch security policy stays in charge of the client-side gate.
    _permissions.setDeferToAgentModes(modes.availableModes.length >= 2);
  }

  /// Records a `current_mode_update` for the next [modeState] read.
  ///
  /// The decoded event is already in flight, so nothing is emitted here.
  void _setCurrentMode(String modeId) {
    final modes = _modeState;
    if (modes == null || modes.currentModeId == modeId) return;
    _modeState = acpd.SessionModeState(
      currentModeId: modeId,
      availableModes: modes.availableModes,
      meta: modes.meta,
    );
  }
}
