import 'events/seat_content_event.dart';
import 'seat_binding.dart';
import 'seat_signal.dart';

abstract interface class AgentRuntimeLogger {
  void warning(String message, {Object? error, StackTrace? stackTrace});
  void error(String message, {Object? error, StackTrace? stackTrace});
}

abstract interface class SeatConnector {
  Future<SeatChannel> connect(SeatBinding binding);
}

abstract interface class SeatChannel {
  Stream<SeatSignal> get signals;

  Stream<SeatContentEvent> get events;

  Future<SeatSubmissionResult> submit(SeatSubmission submission);

  Future<void> cancel(SeatCancelRequest request);

  Future<void> respond(SeatInteractionResponse response);

  Future<void> close();
}

enum SeatRecoveryOutcome { recovered, needsUserAction, failed }

abstract interface class SeatRecoveryHandler {
  Future<SeatRecoveryOutcome> recover({
    required SeatBinding binding,
    required String seatKey,
    required String reason,
  });
}
