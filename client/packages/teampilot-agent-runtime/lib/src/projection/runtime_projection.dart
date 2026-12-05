import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../seat_state.dart';

/// Side-effect-free attention derived from the current event stream.
enum ProjectionAttention { none, permission, question, auth }

/// Whether the projected session is absent, active, or ended.
enum ProjectionPresence { inactive, active, ended }

/// Immutable derived state for one event seat.
final class RuntimeProjectionState with Equatable {
  RuntimeProjectionState({
    this.sequence = 0,
    this.sessionStarted = false,
    this.sessionEnded = false,
    this.turn = TurnState.idle,
    this.activeDeliveryId,
    this.delivery,
    this.pendingInteraction,
    this.usage,
    Map<String, ToolCallSnapshot> tools = const {},
    List<BackgroundWorkItem> backgroundWork = const [],
    this.attention = ProjectionAttention.none,
    this.presence = ProjectionPresence.inactive,
  }) : tools = Map.unmodifiable(tools),
       backgroundWork = List.unmodifiable(backgroundWork);

  final int sequence;
  final bool sessionStarted;
  final bool sessionEnded;
  final TurnState turn;
  final String? activeDeliveryId;
  final PromptDeliveryState? delivery;
  final SeatInteraction? pendingInteraction;
  final UsageSnapshot? usage;
  final Map<String, ToolCallSnapshot> tools;
  final List<BackgroundWorkItem> backgroundWork;
  final ProjectionAttention attention;
  final ProjectionPresence presence;

  @override
  List<Object?> get props => [
    sequence,
    sessionStarted,
    sessionEnded,
    turn,
    activeDeliveryId,
    delivery,
    pendingInteraction,
    usage,
    tools,
    backgroundWork,
    attention,
    presence,
  ];
}

/// A state sink. Ordering and reduction stay outside the sink so replay and
/// live delivery can share the same pure reducer.
abstract interface class RuntimeProjection {
  RuntimeProjectionState get state;

  void update(RuntimeProjectionState state);

  static RuntimeProjectionState reduce(
    RuntimeProjectionState state,
    EventEnvelope envelope,
  ) {
    if (envelope.sequence <= state.sequence) return state;
    final next = _reducePayload(state, envelope.payload);
    return next.copyWith(sequence: envelope.sequence);
  }

  static RuntimeProjectionState _reducePayload(
    RuntimeProjectionState state,
    AgentEvent event,
  ) {
    return switch (event) {
      SessionStarted() => state.copyWith(
        sessionStarted: true,
        sessionEnded: false,
        presence: ProjectionPresence.active,
      ),
      SessionEnded() => state.copyWith(
        sessionEnded: true,
        presence: ProjectionPresence.ended,
        clearInteraction: true,
        attention: ProjectionAttention.none,
      ),
      TurnStarted() => state.copyWith(
        turn: TurnState.running,
        activeDeliveryId: event.deliveryId,
        delivery: PromptDeliveryState.running,
        clearInteraction: true,
        attention: ProjectionAttention.none,
      ),
      TurnCompleted() => _terminalTurn(
        state,
        event.deliveryId,
        TurnState.completed,
        PromptDeliveryState.completed,
      ),
      TurnFailed() => _terminalTurn(
        state,
        event.deliveryId,
        TurnState.failed,
        PromptDeliveryState.failed,
      ),
      TurnCancelled() => _terminalTurn(
        state,
        event.deliveryId,
        TurnState.cancelled,
        PromptDeliveryState.completed,
      ),
      // Content and protocol metadata belong to history, not derived state.
      // The envelope sequence still advances in reduce().
      TextDelta() ||
      UserTextDelta() ||
      ReasoningDelta() ||
      CompactionUpdated() ||
      CompactionSummaryDelta() ||
      ClientNotification() ||
      OutOfTurnRunEnded() => state,
      PlanUpdated() ||
      AvailableCommandsUpdated() ||
      ConfigOptionsUpdated() ||
      CurrentModeUpdated() ||
      SessionInfoUpdated() => state,
      ToolStarted() => _upsertTool(state, event.tool),
      ToolUpdated() => _upsertTool(state, event.tool),
      ToolCompleted() => _completeTool(state, event),
      PermissionRequested() => state.copyWith(
        pendingInteraction: event.interaction,
        attention: ProjectionAttention.permission,
      ),
      QuestionRequested(:final interaction) ||
      PlanRequested(:final interaction) => state.copyWith(
        pendingInteraction: interaction,
        attention: ProjectionAttention.question,
      ),
      InteractionResolved() => _resolveInteraction(state, event.interactionId),
      AuthRequired() => state.copyWith(attention: ProjectionAttention.auth),
      BackgroundWorkChanged() => state.copyWith(backgroundWork: event.items),
      UsageUpdated() => state.copyWith(usage: event.usage),
      PromptAcknowledged() => _acknowledge(state, event.deliveryId),
    };
  }

  static RuntimeProjectionState _terminalTurn(
    RuntimeProjectionState state,
    String deliveryId,
    TurnState turn,
    PromptDeliveryState delivery,
  ) {
    final active = state.activeDeliveryId;
    if (active != null && active != deliveryId) return state;
    return state.copyWith(
      turn: turn,
      activeDeliveryId: deliveryId,
      delivery: delivery,
      clearInteraction: true,
      attention: state.attention == ProjectionAttention.auth
          ? ProjectionAttention.auth
          : ProjectionAttention.none,
    );
  }

  static RuntimeProjectionState _resolveInteraction(
    RuntimeProjectionState state,
    String interactionId,
  ) {
    if (state.pendingInteraction?.id != interactionId) return state;
    return state.copyWith(
      clearInteraction: true,
      attention: ProjectionAttention.none,
    );
  }

  static RuntimeProjectionState _acknowledge(
    RuntimeProjectionState state,
    String deliveryId,
  ) {
    final active = state.activeDeliveryId;
    if (active != null && active != deliveryId) return state;
    final current = state.delivery;
    final delivery =
        current == PromptDeliveryState.queued ||
            current == PromptDeliveryState.submitted ||
            current == null
        ? PromptDeliveryState.acknowledged
        : current;
    return state.copyWith(activeDeliveryId: deliveryId, delivery: delivery);
  }

  static RuntimeProjectionState _upsertTool(
    RuntimeProjectionState state,
    ToolCallSnapshot tool,
  ) {
    final tools = Map<String, ToolCallSnapshot>.of(state.tools)
      ..[tool.id] = tool;
    return state.copyWith(tools: tools);
  }

  static RuntimeProjectionState _completeTool(
    RuntimeProjectionState state,
    ToolCompleted event,
  ) {
    final snapshot = event.snapshot;
    if (snapshot != null) return _upsertTool(state, snapshot);
    final previous = state.tools[event.toolCallId];
    if (previous == null) return state;
    final tools = Map<String, ToolCallSnapshot>.of(state.tools)
      ..[event.toolCallId] = ToolCallSnapshot(
        id: previous.id,
        name: previous.name,
        title: previous.title,
        status: ToolCallStatus.completed,
        inputText: previous.inputText,
        outputText: event.result,
        subagentSessionId: previous.subagentSessionId,
        diffs: previous.diffs,
      );
    return state.copyWith(tools: tools);
  }
}

extension _RuntimeProjectionStateCopy on RuntimeProjectionState {
  RuntimeProjectionState copyWith({
    int? sequence,
    bool? sessionStarted,
    bool? sessionEnded,
    TurnState? turn,
    String? activeDeliveryId,
    PromptDeliveryState? delivery,
    SeatInteraction? pendingInteraction,
    UsageSnapshot? usage,
    Map<String, ToolCallSnapshot>? tools,
    List<BackgroundWorkItem>? backgroundWork,
    ProjectionAttention? attention,
    ProjectionPresence? presence,
    bool clearInteraction = false,
  }) => RuntimeProjectionState(
    sequence: sequence ?? this.sequence,
    sessionStarted: sessionStarted ?? this.sessionStarted,
    sessionEnded: sessionEnded ?? this.sessionEnded,
    turn: turn ?? this.turn,
    activeDeliveryId: activeDeliveryId ?? this.activeDeliveryId,
    delivery: delivery ?? this.delivery,
    pendingInteraction: clearInteraction
        ? null
        : pendingInteraction ?? this.pendingInteraction,
    usage: usage ?? this.usage,
    tools: tools ?? this.tools,
    backgroundWork: backgroundWork ?? this.backgroundWork,
    attention: attention ?? this.attention,
    presence: presence ?? this.presence,
  );
}
