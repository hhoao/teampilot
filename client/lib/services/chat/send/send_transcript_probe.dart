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
  Future<bool> hasLanded(SendTransaction tx) async {
    try {
      return await _hasLanded(tx);
    } on Object catch (error, stackTrace) {
      appLogger.w(
        '[send] transcript probe failed id=${tx.id}',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  @override
  Future<bool> awaitLanded(
    SendTransaction tx, {
    required bool Function() cancelled,
  }) async {
    final started = DateTime.now();
    var diagnosed = false;
    var reportedFailure = false;
    final interval = pollInterval <= Duration.zero
        ? const Duration(milliseconds: 1)
        : pollInterval;
    while (true) {
      if (cancelled()) return false;
      var landed = false;
      try {
        landed = await _hasLanded(tx);
        reportedFailure = false;
      } on Object catch (error, stackTrace) {
        // A read failure must not fail an already-accepted send: keep polling.
        if (!reportedFailure) {
          reportedFailure = true;
          appLogger.w(
            '[send] transcript probe failed id=${tx.id}',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      if (landed) return true;
      if (!diagnosed && DateTime.now().difference(started) >= diagnosticAfter) {
        diagnosed = true;
        appLogger.i(
          '[send] transcript not landed after ${diagnosticAfter.inSeconds}s '
          'id=${tx.id}; keeping the bubble',
        );
      }
      await Future<void>.delayed(interval);
    }
  }
}
