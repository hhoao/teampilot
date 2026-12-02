import 'dart:async';

import '../../../utils/logging/logger.dart';
import 'send_ports.dart';
import 'send_transaction.dart';

/// Polls a transcript predicate until the transaction lands or the send is
/// cancelled.
class SendTranscriptProbe implements SendTranscriptPort {
  SendTranscriptProbe({
    required Future<bool> Function(SendTransaction tx) hasLanded,
    this.pollInterval = const Duration(milliseconds: 400),
    this.diagnosticAfter = const Duration(seconds: 90),
  }) : _hasLanded = hasLanded;

  final Future<bool> Function(SendTransaction tx) _hasLanded;
  final Duration pollInterval;
  final Duration diagnosticAfter;

  @override
  Future<bool> hasLanded(SendTransaction tx) => _hasLanded(tx);

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    final started = DateTime.now();
    var diagnosed = false;
    while (true) {
      if (cancelled()) return false;
      if (await _hasLanded(tx)) return true;
      if (!diagnosed && DateTime.now().difference(started) >= diagnosticAfter) {
        diagnosed = true;
        appLogger.i(
          '[send] transcript not landed after ${diagnosticAfter.inSeconds}s '
          'id=${tx.id}; keeping the bubble',
        );
      }
      await Future<void>.delayed(pollInterval);
    }
  }
}
