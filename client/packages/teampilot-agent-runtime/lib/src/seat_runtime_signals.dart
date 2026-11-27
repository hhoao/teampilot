part of 'seat_runtime.dart';

extension _SeatRuntimeSignals on SeatRuntime {
  void _onSignal(SeatSignal signal, int generation) {
    if (generation != _generation || _disposed || _isTerminalLifecycle) return;
    var changed = false;
    switch (signal) {
      case SeatReadySignal():
        if (_lifecycle != SeatLifecycleState.ready) {
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatReady());
          changed = true;
        }
        if (_connection != ConnectionState.up) {
          _connection = reduceConnection(_connection, ConnectionEstablished());
          changed = true;
        }
        if (_turn == TurnState.completed ||
            _turn == TurnState.cancelled ||
            _turn == TurnState.failed) {
          _turn = reduceTurn(_turn, TurnReset());
          changed = true;
        }
        if (signal.nativeSessionId != null) {
          _binding = _binding.copyWith(
            nativeSession: NativeSessionHandle(signal.nativeSessionId!),
          );
        }
        if (changed) {
          _recordControl(
            typed.SessionStarted(nativeSessionId: signal.nativeSessionId),
          );
        }
        _error = null;
        changed = true;
      case PromptAcknowledgedSignal():
        changed = _advanceDelivery(
          signal.deliveryId,
          DeliveryAcknowledged(),
          nativeRequestId: signal.nativeRequestId,
        );
        if (changed) {
          _recordControl(
            typed.PromptAcknowledged(
              deliveryId: signal.deliveryId,
              nativeRequestId: signal.nativeRequestId,
            ),
          );
        }
      case TurnStartedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        final deliveryChanged = _advanceDelivery(
          signal.deliveryId,
          DeliveryRunning(),
        );
        final turnChanged = _turn == TurnState.idle;
        if (turnChanged) {
          _turn = reduceTurn(_turn, TurnStarted());
        }
        changed = deliveryChanged || turnChanged;
        if (changed) {
          _recordControl(typed.TurnStarted(deliveryId: signal.deliveryId));
        }
      case TurnCompletedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        final deliveryChanged = _advanceDelivery(
          signal.deliveryId,
          DeliveryCompleted(),
        );
        final turnChanged = _isTurnActive();
        if (turnChanged) {
          _turn = reduceTurn(_turn, TurnCompleted());
        }
        changed = _clearPendingInteraction() || deliveryChanged || turnChanged;
        if (deliveryChanged || turnChanged) {
          _recordControl(
            typed.TurnCompleted(
              deliveryId: signal.deliveryId,
              stopReason: signal.stopReason,
            ),
          );
        }
      case TurnCancelledSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        final deliveryChanged = _advanceDelivery(
          signal.deliveryId,
          DeliveryCompleted(),
        );
        final turnChanged = _isTurnActive();
        if (turnChanged) {
          _turn = reduceTurn(_turn, TurnCancelled());
        }
        changed = _clearPendingInteraction() || deliveryChanged || turnChanged;
        if (deliveryChanged || turnChanged) {
          _recordControl(typed.TurnCancelled(deliveryId: signal.deliveryId));
        }
      case TurnFailedSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        final deliveryChanged = _advanceDelivery(
          signal.deliveryId,
          DeliveryFailed(),
          message: signal.message,
        );
        final turnChanged = _isTurnActive();
        if (turnChanged) {
          _turn = reduceTurn(_turn, TurnFailed());
        }
        _error = signal.message;
        changed = true;
        changed = _clearPendingInteraction() || changed;
        if (deliveryChanged || turnChanged) {
          _recordControl(
            typed.TurnFailed(
              deliveryId: signal.deliveryId,
              message: signal.message,
            ),
          );
        }
      case TurnWaitingInputSignal():
        if (!_isActiveDelivery(signal.deliveryId)) return;
        if (_turn == TurnState.running) {
          _turn = reduceTurn(_turn, TurnWaitingInput());
          changed = true;
        }
      case InteractionRequestedSignal():
        _pendingInteraction = signal.interaction;
        changed = true;
        _recordInteraction(signal.interaction);
      case InteractionResolvedSignal():
        if (_pendingInteraction?.id == signal.interactionId) {
          _pendingInteraction = null;
          changed = true;
          _recordControl(
            typed.InteractionResolved(
              interactionId: signal.interactionId,
              response: signal.response,
            ),
          );
        }
      case AuthRequiredSignal():
        if (!_recovering) {
          _recovering = true;
          _recordControl(typed.AuthRequired(signal.message));
          unawaited(_recoverAuth(signal.message));
        }
      case ConnectionLostSignal():
        if (_pendingInteraction != null) {
          _pendingInteraction = null;
          changed = true;
        }
        if (_connection == ConnectionState.up ||
            _connection == ConnectionState.degraded ||
            _connection == ConnectionState.reconnecting) {
          _connection = reduceConnection(_connection, ConnectionDown());
          _error = signal.message;
          changed = true;
          unawaited(reconnect());
        }
      case SeatClosedSignal():
        _pendingInteraction = null;
        if (!_isTerminalLifecycle) {
          _recordControl(typed.SessionEnded(reason: 'seat channel closed'));
          _lifecycle = reduceSeatLifecycle(_lifecycle, SeatEnded());
          if (_connection != ConnectionState.closed) {
            _connection = reduceConnection(_connection, ConnectionClosed());
          }
          _failActiveDeliveries();
          changed = true;
        }
    }
    if (changed) _publish();
  }

  void _onContent(SeatContentEvent content, int generation) {
    if (generation != _generation || _disposed || _isTerminalLifecycle) return;
    _ingestDraft(
      EventDraft(
        seat: EventSeatRef(
          sessionId: _seat.sessionId,
          memberId: _seat.memberId,
        ),
        agentId: _binding.agentId,
        source: switch (_binding.protocol) {
          AgentProtocol.acp => EventSource.acp,
          AgentProtocol.tui => EventSource.tui,
          AgentProtocol.headless => EventSource.headless,
        },
        occurredAt: content.occurredAt ?? _clock(),
        sourceCursor: content.sourceCursor,
        nativeEventId: content.nativeEventId,
        payload: content.payload,
      ),
    );
  }

  void _recordControl(typed.AgentEvent payload) {
    _ingestDraft(
      EventDraft(
        seat: EventSeatRef(
          sessionId: _seat.sessionId,
          memberId: _seat.memberId,
        ),
        agentId: _binding.agentId,
        source: EventSource.runtime,
        occurredAt: _clock(),
        payload: payload,
      ),
    );
  }

  void _recordInteraction(SeatInteraction interaction) {
    switch (interaction.kind) {
      case SeatInteractionKind.permission:
        _recordControl(typed.PermissionRequested(interaction));
      case SeatInteractionKind.question:
        _recordControl(typed.QuestionRequested(interaction));
      case SeatInteractionKind.authChallenge:
        _recordControl(typed.AuthRequired(interaction.title));
      case SeatInteractionKind.plan:
        _recordControl(typed.PlanRequested(interaction));
    }
  }

  void _ingestDraft(EventDraft draft) {
    unawaited(
      eventIngress
          .ingest(draft)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              logger.error(
                'failed to ingest seat event',
                error: error,
                stackTrace: stackTrace,
              );
            },
          ),
    );
  }
}
