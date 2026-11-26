import 'package:equatable/equatable.dart';

import '../seat_interaction.dart';
import '../seat_signal.dart';

/// Lifecycle of one native tool call.
enum ToolCallStatus { pending, running, completed, failed, cancelled }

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
  }) : assert(id.length > 0),
       assert(name.length > 0);

  final String id;
  final String name;
  final String? title;
  final ToolCallStatus status;
  final String? inputText;
  final String? outputText;

  @override
  List<Object?> get props => [id, name, title, status, inputText, outputText];
}

/// Native usage values. Null means unknown; it never means zero.
final class UsageSnapshot with Equatable {
  factory UsageSnapshot({
    int? inputTokens,
    int? outputTokens,
    int? cacheReadTokens,
    int? cacheWriteTokens,
    int? totalTokens,
    num? cost,
    String? currency,
  }) {
    for (final value in [
      inputTokens,
      outputTokens,
      cacheReadTokens,
      cacheWriteTokens,
      totalTokens,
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
    this.cost,
    this.currency,
  });

  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;
  final int? totalTokens;
  final num? cost;
  final String? currency;

  @override
  List<Object?> get props => [
    inputTokens,
    outputTokens,
    cacheReadTokens,
    cacheWriteTokens,
    totalTokens,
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
  const TurnCompleted({required this.deliveryId});

  final String deliveryId;

  @override
  List<Object?> get props => [deliveryId];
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
