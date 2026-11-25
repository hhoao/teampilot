import 'package:equatable/equatable.dart';

import 'seat_signal.dart';

/// Kind of a protocol-originated interaction that requires a seat response.
enum SeatInteractionKind { permission, question, plan, authChallenge }

/// How a presented option resolves an interaction.
enum SeatInteractionOptionKind {
  allowOnce,
  allowAlways,
  rejectOnce,
  rejectAlways,
  submit,
}

/// One selectable option of a [SeatInteraction].
final class SeatInteractionOption extends Equatable {
  const SeatInteractionOption({
    required this.id,
    required this.label,
    required this.kind,
  });

  final String id;
  final String label;
  final SeatInteractionOptionKind kind;

  @override
  List<Object?> get props => [id, label, kind];
}

/// A protocol-neutral interaction request decoded by a protocol driver.
///
/// Drivers set [id] to the native correlation id (ACP uses `toolCallId`).
/// [payload] is the protocol-specific detail carried alongside [options];
/// only wire-boundary decoders create it.
final class SeatInteraction extends Equatable {
  const SeatInteraction({
    required this.id,
    required this.kind,
    required this.title,
    required this.options,
    this.payload = const {},
  });

  final String id;
  final SeatInteractionKind kind;
  final String title;
  final List<SeatInteractionOption> options;
  final Map<String, Object?> payload;

  @override
  List<Object?> get props => [id, kind, title, options, payload];
}

final class InteractionRequestedSignal implements SeatSignal {
  const InteractionRequestedSignal(this.interaction);

  final SeatInteraction interaction;
}

final class InteractionResolvedSignal implements SeatSignal {
  const InteractionResolvedSignal({required this.interactionId});

  final String interactionId;
}
