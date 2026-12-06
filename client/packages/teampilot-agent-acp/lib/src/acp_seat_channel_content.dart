part of 'acp_seat_channel.dart';

ConfigOptionSnapshot? _modelConfigOption(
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

bool _isMetadataUpdate(acpd.SessionUpdate update) =>
    update is acpd.ConfigOptionSessionUpdate ||
    update is acpd.AvailableCommandsSessionUpdate ||
    update is acpd.CurrentModeSessionUpdate ||
    update is acpd.SessionInfoSessionUpdate;

extension AcpSeatChannelReplayWindow on AcpSeatChannel {
  /// True while frames must be dropped as load/resume replay.
  ///
  /// Once a replay carries start/end markers, only the bracketed window is
  /// dropped, so live out-of-turn output after the end marker reaches the
  /// transcript. A replay with no markers keeps the blind suppression until
  /// the first prompt.
  bool get _replaySuppressing =>
      _suppressBootstrapUpdates && _replayMarkerWindow != false;
}

void _flushPending<T>(List<T> pending, StreamController<T> controller) {
  final events = List<T>.of(pending);
  pending.clear();
  for (final event in events) {
    if (!controller.isClosed) controller.add(event);
  }
}

extension AcpSeatChannelContent on AcpSeatChannel {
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
      if (payload is CurrentModeUpdated) _setCurrentMode(payload.modeId);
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
}
