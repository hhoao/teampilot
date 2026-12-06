import 'package:equatable/equatable.dart';

import '../seat_interaction.dart';
import '../seat_signal.dart';
import 'tool_call_kind.dart';

/// Lifecycle of one native tool call.
enum ToolCallStatus { pending, running, completed, failed, cancelled }

/// One file replacement reported by a tool call (`ToolCallContent::Diff`).
///
/// ACP sends the pre-image ([oldText], absent when the tool created the file)
/// and the post-image ([newText]) rather than a unified patch.
final class ToolDiffSnapshot with Equatable {
  const ToolDiffSnapshot({
    required this.path,
    required this.newText,
    this.oldText,
  });

  final String path;
  final String newText;
  final String? oldText;

  @override
  List<Object?> get props => [path, oldText, newText];
}

/// A complete tool-call value, not a nullable patch.
///
/// Decoders must merge native patches before constructing this snapshot so an
/// absent field and an explicitly cleared field remain distinguishable.
final class ToolCallSnapshot with Equatable {
  const ToolCallSnapshot({
    required this.id,
    required this.name,
    required this.status,
    this.title,
    this.inputText,
    this.outputText,
    this.subagentSessionId,
    this.kind,
    this.locations = const [],
    this.diffs = const [],
  }) : assert(id.length > 0),
       assert(name.length > 0);

  final String id;
  final String name;
  final String? title;
  final ToolCallStatus status;
  final String? inputText;
  final String? outputText;

  /// Semantic class reported by the agent. Null when it reported none.
  final ToolCallKind? kind;

  /// Files the call touched, in wire order. Empty for tools without paths.
  final List<ToolLocationSnapshot> locations;

  /// Child ACP session announced by the subagents RFD through the tool call's
  /// `_meta.subagent_session_info`. Null for ordinary tool calls.
  final String? subagentSessionId;

  /// File replacements reported in the same tool call, in wire order.
  final List<ToolDiffSnapshot> diffs;

  @override
  List<Object?> get props => [
    id,
    name,
    title,
    status,
    inputText,
    outputText,
    subagentSessionId,
    kind,
    locations,
    diffs,
  ];
}

/// Native usage values. Null means unknown; it never means zero.
final class UsageSnapshot with Equatable {
  factory UsageSnapshot({
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    int? cacheWriteTokens,
    int? totalTokens,
    int? contextWindowTokens,
    num? cost,
    String? currency,
  }) {
    for (final value in [
      inputTokens,
      outputTokens,
      cacheReadTokens,
      cacheWriteTokens,
      totalTokens,
      contextWindowTokens,
    ]) {
      if (value != null && value < 0) {
        throw ArgumentError.value(value, 'tokens', 'must be non-negative');
      }
    }
    if (cost != null && (!cost.isFinite || cost < 0)) {
      throw ArgumentError.value(
        cost,
        'cost',
        'must be finite and non-negative',
      );
    }
    return UsageSnapshot._(
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cacheReadTokens: cacheReadTokens,
      cacheWriteTokens: cacheWriteTokens,
      totalTokens: totalTokens,
      contextWindowTokens: contextWindowTokens,
      cost: cost,
      currency: currency,
    );
  }

  const UsageSnapshot._({
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.totalTokens,
    this.contextWindowTokens,
    this.cost,
    this.currency,
  });

  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;
  final int? totalTokens;
  final int? contextWindowTokens;
  final num? cost;
  final String? currency;

  @override
  List<Object?> get props => [
    inputTokens,
    outputTokens,
    cacheReadTokens,
    cacheWriteTokens,
    totalTokens,
    contextWindowTokens,
    cost,
    currency,
  ];
}

/// State of background work displayed independently from the active turn.
enum BackgroundWorkStatus { pending, running, completed, failed, cancelled }

final class BackgroundWorkItem with Equatable {
  const BackgroundWorkItem({
    required this.id,
    required this.label,
    required this.status,
  }) : assert(id.length > 0),
       assert(label.length > 0);

  final String id;
  final String label;
  final BackgroundWorkStatus status;

  @override
  List<Object?> get props => [id, label, status];
}

enum PlanEntryPriority { high, medium, low }

enum PlanEntryStatus { pending, inProgress, completed }

/// Lifecycle of a context-window compaction reported by the agent.
enum CompactionStatus { inProgress, completed, failed, cancelled, other }

final class PlanEntrySnapshot with Equatable {
  const PlanEntrySnapshot({
    required this.content,
    required this.priority,
    required this.status,
  });

  final String content;
  final PlanEntryPriority priority;
  final PlanEntryStatus status;

  @override
  List<Object?> get props => [content, priority, status];
}

final class AvailableCommandSnapshot with Equatable {
  const AvailableCommandSnapshot({
    required this.name,
    required this.description,
    this.inputHint,
  });

  final String name;
  final String description;
  final String? inputHint;

  @override
  List<Object?> get props => [name, description, inputHint];
}

final class ConfigChoiceSnapshot with Equatable {
  const ConfigChoiceSnapshot({
    required this.value,
    required this.name,
    this.description,
    this.credits,
  });

  final String value;
  final String name;
  final String? description;

  /// Account credit multiplier reported in the choice's `_meta.credits`.
  final String? credits;

  @override
  List<Object?> get props => [value, name, description, credits];
}

final class ConfigOptionSnapshot with Equatable {
  const ConfigOptionSnapshot({
    required this.id,
    required this.name,
    required this.type,
    this.currentValue,
    this.currentBoolean,
    this.options = const [],
    this.description,
    this.category,
  });

  final String id;
  final String name;
  final String type;
  final String? currentValue;
  final bool? currentBoolean;
  final List<ConfigChoiceSnapshot> options;
  final String? description;
  final String? category;

  @override
  List<Object?> get props => [
    id,
    name,
    type,
    currentValue,
    currentBoolean,
    options,
    description,
    category,
  ];
}

/// Protocol-neutral content and lifecycle events published by a seat.
sealed class AgentEvent with Equatable {
  const AgentEvent();
}

final class SessionStarted extends AgentEvent {
  const SessionStarted({this.nativeSessionId});

  final String? nativeSessionId;

  @override
  List<Object?> get props => [nativeSessionId];
}

final class SessionEnded extends AgentEvent {
  const SessionEnded({this.reason});

  final String? reason;

  @override
  List<Object?> get props => [reason];
}

final class TurnStarted extends AgentEvent {
  const TurnStarted({required this.deliveryId, this.nativeRequestId});

  final String deliveryId;
  final String? nativeRequestId;

  @override
  List<Object?> get props => [deliveryId, nativeRequestId];
}

final class TurnCompleted extends AgentEvent {
  const TurnCompleted({required this.deliveryId, this.stopReason});

  final String deliveryId;
  final String? stopReason;

  @override
  List<Object?> get props => [deliveryId, stopReason];
}

final class TurnFailed extends AgentEvent {
  const TurnFailed({required this.deliveryId, required this.message});

  final String deliveryId;
  final String message;

  @override
  List<Object?> get props => [deliveryId, message];
}

final class TurnCancelled extends AgentEvent {
  const TurnCancelled({required this.deliveryId});

  final String deliveryId;

  @override
  List<Object?> get props => [deliveryId];
}

final class TextDelta extends AgentEvent {
  const TextDelta(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

final class UserTextDelta extends AgentEvent {
  const UserTextDelta(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

/// The agent compacted (or is compacting) the conversation history.
///
/// Null [summary] and [error] mean "unchanged" so a status-only patch does not
/// clear retained content.
final class CompactionUpdated extends AgentEvent {
  const CompactionUpdated({
    required this.compactionId,
    required this.status,
    this.summary,
    this.error,
  });

  final String compactionId;
  final CompactionStatus status;
  final String? summary;
  final String? error;

  @override
  List<Object?> get props => [compactionId, status, summary, error];
}

/// A streamed chunk of the retained summary for [compactionId].
final class CompactionSummaryDelta extends AgentEvent {
  const CompactionSummaryDelta({
    required this.compactionId,
    required this.text,
  });

  final String compactionId;
  final String text;

  @override
  List<Object?> get props => [compactionId, text];
}

final class OutOfTurnRunEnded extends AgentEvent {
  const OutOfTurnRunEnded({this.reason});

  final String? reason;

  @override
  List<Object?> get props => [reason];
}

final class ClientNotification extends AgentEvent {
  const ClientNotification({required this.method, required this.params});

  final String method;
  final Map<String, Object?> params;

  @override
  List<Object?> get props => [method, params];
}

final class ReasoningDelta extends AgentEvent {
  const ReasoningDelta(this.text);

  final String text;

  @override
  List<Object?> get props => [text];
}

final class PlanUpdated extends AgentEvent {
  PlanUpdated(Iterable<PlanEntrySnapshot> entries)
    : entries = List.unmodifiable(entries);

  final List<PlanEntrySnapshot> entries;

  @override
  List<Object?> get props => [entries];
}

final class AvailableCommandsUpdated extends AgentEvent {
  AvailableCommandsUpdated(Iterable<AvailableCommandSnapshot> commands)
    : commands = List.unmodifiable(commands);

  final List<AvailableCommandSnapshot> commands;

  @override
  List<Object?> get props => [commands];
}

final class ConfigOptionsUpdated extends AgentEvent {
  ConfigOptionsUpdated(Iterable<ConfigOptionSnapshot> options)
    : options = List.unmodifiable(options);

  final List<ConfigOptionSnapshot> options;

  @override
  List<Object?> get props => [options];
}

final class CurrentModeUpdated extends AgentEvent {
  const CurrentModeUpdated(this.modeId);

  final String modeId;

  @override
  List<Object?> get props => [modeId];
}

final class SessionInfoUpdated extends AgentEvent {
  const SessionInfoUpdated({this.title, this.updatedAt});

  final String? title;
  final String? updatedAt;

  @override
  List<Object?> get props => [title, updatedAt];
}

final class ToolStarted extends AgentEvent {
  const ToolStarted(this.tool);

  final ToolCallSnapshot tool;

  @override
  List<Object?> get props => [tool];
}

/// Replaces the complete previous snapshot for [ToolCallSnapshot.id].
final class ToolUpdated extends AgentEvent {
  const ToolUpdated(this.tool);

  final ToolCallSnapshot tool;

  @override
  List<Object?> get props => [tool];
}

/// Completes a tool call, optionally replacing its projected snapshot.
///
/// [snapshot] must have the same id as [toolCallId] and a completed status. It
/// preserves identity fields that a simple completion result cannot carry.
final class ToolCompleted extends AgentEvent {
  const ToolCompleted({required this.toolCallId, this.result, this.snapshot});

  final String toolCallId;
  final String? result;
  final ToolCallSnapshot? snapshot;

  @override
  List<Object?> get props => [toolCallId, result, snapshot];
}

final class PermissionRequested extends AgentEvent {
  const PermissionRequested(this.interaction);

  final SeatInteraction interaction;

  @override
  List<Object?> get props => [interaction];
}

final class QuestionRequested extends AgentEvent {
  const QuestionRequested(this.interaction);

  final SeatInteraction interaction;

  @override
  List<Object?> get props => [interaction];
}

final class PlanRequested extends AgentEvent {
  const PlanRequested(this.interaction);

  final SeatInteraction interaction;

  @override
  List<Object?> get props => [interaction];
}

final class InteractionResolved extends AgentEvent {
  const InteractionResolved({required this.interactionId, this.response});

  final String interactionId;
  final SeatInteractionResponse? response;

  @override
  List<Object?> get props => [interactionId, response];
}

final class AuthRequired extends AgentEvent {
  const AuthRequired(this.message);

  final String message;

  @override
  List<Object?> get props => [message];
}

final class BackgroundWorkChanged extends AgentEvent {
  BackgroundWorkChanged(Iterable<BackgroundWorkItem> items)
    : items = List.unmodifiable(items);

  final List<BackgroundWorkItem> items;

  @override
  List<Object?> get props => [items];
}

final class UsageUpdated extends AgentEvent {
  const UsageUpdated(this.usage);

  final UsageSnapshot usage;

  @override
  List<Object?> get props => [usage];
}

final class PromptAcknowledged extends AgentEvent {
  const PromptAcknowledged({required this.deliveryId, this.nativeRequestId});

  final String deliveryId;
  final String? nativeRequestId;

  @override
  List<Object?> get props => [deliveryId, nativeRequestId];
}
