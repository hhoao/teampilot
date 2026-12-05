import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';

import 'agent_event.dart';

/// Stable session/member identity to which an event belongs.
final class EventSeatRef with Equatable {
  const EventSeatRef({required this.sessionId, required this.memberId})
    : assert(sessionId.length > 0),
      assert(memberId.length > 0);

  final String sessionId;
  final String memberId;

  @override
  List<Object?> get props => [sessionId, memberId];
}

enum EventSource { runtime, acp, tui, headless, hook }

/// Opaque monotonic position in one event source.
final class EventCursor with Equatable {
  const EventCursor({required this.source, required this.value})
    : assert(value.length > 0);

  final EventSource source;
  final String value;

  @override
  List<Object?> get props => [source, value];
}

/// Input to ingress before identity and per-seat sequence have been assigned.
final class EventDraft with Equatable {
  const EventDraft({
    required this.seat,
    required this.agentId,
    required this.source,
    required this.occurredAt,
    required this.payload,
    this.sourceCursor,
    this.nativeEventId,
  });

  final EventSeatRef seat;
  final AgentId agentId;
  final EventSource source;
  final EventCursor? sourceCursor;
  final DateTime occurredAt;
  final String? nativeEventId;
  final AgentEvent payload;

  @override
  List<Object?> get props => [
    seat,
    agentId,
    source,
    sourceCursor,
    occurredAt,
    nativeEventId,
    payload,
  ];
}

/// Durable identity and ordering for one typed event.
final class EventEnvelope with Equatable {
  const EventEnvelope({
    required this.eventId,
    required this.seat,
    required this.agentId,
    required this.sequence,
    required this.occurredAt,
    required this.source,
    required this.payload,
    this.sourceCursor,
    this.nativeEventId,
  }) : assert(eventId.length > 0),
       assert(sequence >= 0);

  final String eventId;
  final EventSeatRef seat;
  final AgentId agentId;
  final int sequence;
  final DateTime occurredAt;
  final EventSource source;
  final EventCursor? sourceCursor;
  final String? nativeEventId;
  final AgentEvent payload;

  @override
  List<Object?> get props => [
    eventId,
    seat,
    agentId,
    sequence,
    occurredAt,
    source,
    sourceCursor,
    nativeEventId,
    payload,
  ];
}
