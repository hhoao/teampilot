import 'tui_bracketed_paste_writer.dart';
import 'tui_delivery_outcome.dart';
import 'tui_protocol_config.dart';
import 'tui_screen_probe.dart';
import 'tui_submission_machine.dart';
import 'tui_surface.dart';

final class TuiCrAckRunner {
  TuiCrAckRunner({
    required TuiSurface surface,
    required TuiBracketedPasteWriter writer,
    required TuiProtocolConfig config,
    required TuiSubmission machine,
    required bool Function() isAcked,
    required bool Function() isAborted,
  }) : _surface = surface,
       _writer = writer,
       _config = config,
       _machine = machine,
       _isAcked = isAcked,
       _isAborted = isAborted;

  final TuiSurface _surface;
  final TuiBracketedPasteWriter _writer;
  final TuiProtocolConfig _config;
  final TuiSubmission _machine;
  final bool Function() _isAcked;
  final bool Function() _isAborted;

  Future<TuiDeliveryOutcome> run(TuiPromptAnchor anchor) {
    if (_config.crAckConfig.hookSubmitAck) {
      return _hookOnlyCr();
    }
    if (_config.crAckConfig.strategy == TuiCrAckStrategy.timed) {
      return _timedCr();
    }
    return _anchoredCr(anchor);
  }

  Future<TuiDeliveryOutcome> _hookOnlyCr() async {
    final deadline = DateTime.now().add(_config.timing.sendAckTimeout);
    final configured = _config.timing.crMaxAttempts;
    final maxTotalAttempts = configured < 1 ? 1 : configured;
    for (var attempt = 0; attempt < maxTotalAttempts; attempt++) {
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      if (attempt > 0 && _machine.awaitingAckExpired) {
        return TuiDeliveryOutcome.crStuck;
      }
      await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      final acked = await _pollForHookAck(
        deadline,
        attemptedAt: DateTime.now(),
      );
      if (acked) return TuiDeliveryOutcome.submitted;
      if (DateTime.now().isAfter(deadline) || _machine.awaitingAckExpired) {
        break;
      }
      if (attempt + 1 >= maxTotalAttempts || !_machine.canRetryCr) break;
      _machine.noteCrRetry();
    }
    return TuiDeliveryOutcome.crStuck;
  }

  Future<bool> _pollForHookAck(
    DateTime deadline, {
    required DateTime attemptedAt,
  }) async {
    final remainingTotal = deadline.difference(attemptedAt);
    if (remainingTotal <= Duration.zero) return _isAcked();
    final timeout =
        _config.timing.pollTimeout > Duration.zero &&
            _config.timing.pollTimeout < remainingTotal
        ? _config.timing.pollTimeout
        : remainingTotal;
    final pollDeadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(pollDeadline)) {
      if (_isAcked()) return true;
      if (_isAborted()) return false;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      await _waitForPaint(_slice(remaining));
    }
    return _isAcked();
  }

  Future<TuiDeliveryOutcome> _timedCr() async {
    if (_isAcked()) return TuiDeliveryOutcome.submitted;
    if (_isAborted()) return TuiDeliveryOutcome.aborted;
    await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
    await Future<void>.delayed(_config.timing.afterCr);
    return TuiDeliveryOutcome.submitted;
  }

  Future<TuiDeliveryOutcome> _anchoredCr(TuiPromptAnchor anchor) async {
    final maxRetries = _config.timing.crMaxAttempts < 0
        ? 0
        : _config.timing.crMaxAttempts;
    var retries = 0;
    while (true) {
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      if (_machine.awaitingAckExpired) return TuiDeliveryOutcome.crStuck;
      if (retries > 0) {
        if (!_crRetrySafeToResend(anchor)) {
          await _surface.sync();
          if (_isAcked()) return TuiDeliveryOutcome.submitted;
          if (_isSubmittedAfterCr(anchor)) return TuiDeliveryOutcome.submitted;
          break;
        }
      }
      await _writer.submitCr(canExecute: () => !_isAcked() && !_isAborted());
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (_isAborted()) return TuiDeliveryOutcome.aborted;
      await Future<void>.delayed(_config.timing.afterCr);
      if (_isAcked()) return TuiDeliveryOutcome.submitted;
      if (await _pollForCrAck(anchor)) return TuiDeliveryOutcome.submitted;
      if (retries >= maxRetries || !_machine.canRetryCr) break;
      _machine.noteCrRetry();
      retries++;
    }
    return TuiDeliveryOutcome.crStuck;
  }

  bool _crRetrySafeToResend(TuiPromptAnchor anchor) {
    switch (_config.crAckConfig.strategy) {
      case TuiCrAckStrategy.composerMovesDown:
      case TuiCrAckStrategy.anchorCellClears:
        return needleStaysInCursorZone(_surface.grid, anchor.needle);
      case TuiCrAckStrategy.timed:
        return false;
    }
  }

  Future<bool> _pollForCrAck(TuiPromptAnchor anchor) async {
    final timeout = _config.timing.pollTimeout;
    if (timeout <= Duration.zero) {
      await _surface.sync();
      return _isSubmittedAfterCr(anchor);
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_isAcked()) return true;
      if (_isAborted()) return false;
      await _surface.sync();
      if (_isSubmittedAfterCr(anchor)) return true;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      await _waitForPaint(_slice(remaining));
    }
    await _surface.sync();
    return _isSubmittedAfterCr(anchor);
  }

  bool _isSubmittedAfterCr(TuiPromptAnchor anchor) => isTuiPromptSubmitted(
    _surface.grid,
    anchor,
    strategy: _config.crAckConfig.strategy,
    scanRows: _probeScanRows,
  );

  int get _probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  Duration _slice(Duration remaining) {
    final interval = _config.timing.pollInterval;
    return interval <= Duration.zero || remaining < interval
        ? remaining
        : interval;
  }

  Future<void> _waitForPaint(Duration timeout) async {
    await Future.any<void>([
      _surface.painted(timeout: timeout),
      if (_config.timing.pollInterval > Duration.zero)
        Future<void>.delayed(timeout),
    ]);
  }
}
