import 'dart:async';

import 'package:equatable/equatable.dart';

/// Settle intervals retained from the production full-screen TUI path.
abstract final class TuiInjectAckTiming {
  TuiInjectAckTiming._();

  static const afterClear = Duration(milliseconds: 350);
  static const afterPaste = Duration(milliseconds: 700);
  static const afterCr = Duration(milliseconds: 800);
  static const afterReinject = Duration(milliseconds: 500);
  static const crMaxAttempts = 4;
  static const reinjectMaxAttempts = 2;
  static const nudgeMaxAttempts = 4;
}

final class TuiAutomationTiming extends Equatable {
  const TuiAutomationTiming({
    required this.afterClear,
    required this.afterPaste,
    required this.afterCr,
    required this.afterReinject,
    required this.crMaxAttempts,
    required this.reinjectMaxAttempts,
    required this.nudgeMaxAttempts,
    required this.scanRows,
    this.pollTimeout = const Duration(seconds: 3),
    this.pollInterval = const Duration(milliseconds: 100),
    this.afterPasteAck = Duration.zero,
    this.afterDismissPopup = Duration.zero,
    this.stagingMaxAttempts = 1,
    this.stagingRetryInterval = Duration.zero,
    this.sendAckTimeout = const Duration(seconds: 12),
  });

  static const productionTiming = TuiAutomationTiming(
    afterClear: TuiInjectAckTiming.afterClear,
    afterPaste: TuiInjectAckTiming.afterPaste,
    afterCr: TuiInjectAckTiming.afterCr,
    afterReinject: TuiInjectAckTiming.afterReinject,
    crMaxAttempts: TuiInjectAckTiming.crMaxAttempts,
    reinjectMaxAttempts: TuiInjectAckTiming.reinjectMaxAttempts,
    nudgeMaxAttempts: TuiInjectAckTiming.nudgeMaxAttempts,
    scanRows: 24,
    pollTimeout: Duration(seconds: 8),
    pollInterval: Duration(milliseconds: 100),
    afterPasteAck: Duration(milliseconds: 800),
    afterDismissPopup: Duration(milliseconds: 150),
    stagingMaxAttempts: 90,
    stagingRetryInterval: Duration(seconds: 2),
    sendAckTimeout: Duration(seconds: 12),
  );

  static const instantTiming = TuiAutomationTiming(
    afterClear: Duration.zero,
    afterPaste: Duration.zero,
    afterCr: Duration.zero,
    afterReinject: Duration.zero,
    crMaxAttempts: 2,
    reinjectMaxAttempts: 1,
    nudgeMaxAttempts: 2,
    scanRows: 24,
    pollTimeout: Duration.zero,
    pollInterval: Duration.zero,
    stagingMaxAttempts: 2,
    sendAckTimeout: Duration.zero,
  );

  static const controlledTiming = TuiAutomationTiming(
    afterClear: Duration.zero,
    afterPaste: Duration.zero,
    afterCr: Duration.zero,
    afterReinject: Duration.zero,
    crMaxAttempts: 2,
    reinjectMaxAttempts: 1,
    nudgeMaxAttempts: 2,
    scanRows: 24,
    pollTimeout: Duration(milliseconds: 20),
    pollInterval: Duration(milliseconds: 1),
    stagingMaxAttempts: 2,
    sendAckTimeout: Duration(milliseconds: 500),
  );

  factory TuiAutomationTiming.production() => productionTiming;
  factory TuiAutomationTiming.instant() => instantTiming;
  factory TuiAutomationTiming.controlled() => controlledTiming;

  final Duration afterClear;
  final Duration afterPaste;
  final Duration afterCr;
  final Duration afterReinject;
  final int crMaxAttempts;
  final int reinjectMaxAttempts;
  final int nudgeMaxAttempts;
  final int scanRows;
  final Duration pollTimeout;
  final Duration pollInterval;
  final int stagingMaxAttempts;
  final Duration stagingRetryInterval;
  final Duration sendAckTimeout;
  final Duration afterPasteAck;
  final Duration afterDismissPopup;

  @override
  List<Object?> get props => [
    afterClear,
    afterPaste,
    afterCr,
    afterReinject,
    crMaxAttempts,
    reinjectMaxAttempts,
    nudgeMaxAttempts,
    scanRows,
    pollTimeout,
    pollInterval,
    stagingMaxAttempts,
    stagingRetryInterval,
    sendAckTimeout,
    afterPasteAck,
    afterDismissPopup,
  ];
}

/// Zero-based attempt with inclusive [maxAttempts] cap.
typedef TuiAckAttempt = ({int attempt, int maxAttempts});

enum TuiAckPollOutcome { acked, exhausted, aborted }

Future<TuiAckPollOutcome> tuiAckPollRetry({
  required Duration settle,
  required int maxAttempts,
  required bool Function() aborted,
  required FutureOr<bool> Function(TuiAckAttempt attempt) isAcked,
  required Future<void> Function(TuiAckAttempt attempt) onRetry,
  void Function(TuiAckAttempt attempt)? onStillPending,
  void Function(TuiAckAttempt attempt)? onAcked,
}) async {
  assert(maxAttempts >= 0);
  for (var attempt = 0; attempt <= maxAttempts; attempt++) {
    if (aborted()) return TuiAckPollOutcome.aborted;
    await Future<void>.delayed(settle);
    if (aborted()) return TuiAckPollOutcome.aborted;

    final ctx = (attempt: attempt, maxAttempts: maxAttempts);
    if (await isAcked(ctx)) {
      onAcked?.call(ctx);
      return TuiAckPollOutcome.acked;
    }
    onStillPending?.call(ctx);
    if (attempt < maxAttempts) {
      await onRetry(ctx);
    }
  }
  return TuiAckPollOutcome.exhausted;
}
