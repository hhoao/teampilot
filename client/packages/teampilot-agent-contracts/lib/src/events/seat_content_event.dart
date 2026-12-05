import 'package:equatable/equatable.dart';

import 'agent_event.dart';
import 'event_envelope.dart';

/// Typed content emitted by a protocol driver before runtime identity is added.
final class SeatContentEvent with Equatable {
  const SeatContentEvent({
    required this.payload,
    this.sourceCursor,
    this.nativeEventId,
    this.occurredAt,
  });

  final AgentEvent payload;
  final EventCursor? sourceCursor;
  final String? nativeEventId;
  final DateTime? occurredAt;

  @override
  List<Object?> get props => [payload, sourceCursor, nativeEventId, occurredAt];
}
