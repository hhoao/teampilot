import 'package:equatable/equatable.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import 'seat_ref.dart';
import 'seat_state.dart';

final class SeatSnapshot extends Equatable {
  const SeatSnapshot({
    required this.seat,
    required this.binding,
    required this.lifecycle,
    required this.connection,
    required this.turn,
    required this.activeDelivery,
    required this.generation,
    this.error,
    this.pendingInteraction,
  });

  final SeatRef seat;
  final SeatBinding binding;
  final SeatLifecycleState lifecycle;
  final ConnectionState connection;
  final TurnState turn;
  final PromptReceipt? activeDelivery;
  final int generation;
  final String? error;
  final SeatInteraction? pendingInteraction;

  @override
  List<Object?> get props => [
    seat,
    binding,
    lifecycle,
    connection,
    turn,
    activeDelivery,
    generation,
    error,
    pendingInteraction,
  ];
}
