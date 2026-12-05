import 'tui_protocol_config.dart';
import 'tui_screen_probe.dart';
import 'tui_surface.dart';

final class TuiPasteProbe {
  TuiPasteProbe({
    required TuiSurface surface,
    required TuiProtocolConfig config,
    required bool Function() isAborted,
  }) : _surface = surface,
       _config = config,
       _isAborted = isAborted;

  final TuiSurface _surface;
  final TuiProtocolConfig _config;
  final bool Function() _isAborted;

  int get probeScanRows {
    final rows = _surface.grid.rows;
    if (rows <= 0) return _config.timing.scanRows;
    return rows > _config.timing.scanRows ? rows : _config.timing.scanRows;
  }

  TuiPromptAnchor? locatePasteAck(String needle) {
    final grid = _surface.grid;
    final TuiPromptAnchor? primary;
    if (_config.crAckConfig.pasteBaseline) {
      primary = locateTuiPromptNeedle(
        grid,
        needle,
        scanRows: probeScanRows,
        bottomPad: _config.crAckConfig.pasteZoneBottomPad,
      );
    } else {
      primary = locateNeedleInCursorZone(grid, needle);
    }
    if (primary != null) return primary;
    return _config.crAckConfig.pasteBaseline
        ? locateCollapsedTuiPasteNeedle(
            grid,
            scanRows: probeScanRows,
            bottomPad: _config.crAckConfig.pasteZoneBottomPad,
          )
        : locateCollapsedPasteInCursorZone(grid);
  }

  Future<TuiPromptAnchor?> pollForNeedle(
    String needle, {
    required Duration minSettle,
    Duration? pollTimeout,
  }) async {
    if (minSettle > Duration.zero) {
      await Future<void>.delayed(minSettle);
    }
    final timeout = pollTimeout ?? _config.timing.pollTimeout;
    if (timeout <= Duration.zero) {
      await _surface.sync();
      return locatePasteAck(needle);
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (_isAborted()) return null;
      await _surface.sync();
      final anchor = locatePasteAck(needle);
      if (anchor != null) return anchor;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      final slice = _slice(remaining);
      await _waitForPaint(slice);
    }
    return null;
  }

  Future<TuiPromptAnchor?> captureBaseline(String needle) async {
    if (!_config.crAckConfig.pasteBaseline) return null;
    await _surface.sync();
    var hit = locatePasteAck(needle);
    final composerRow = tuiPasteZoneComposerRow(
      _surface.grid,
      bottomPad: _config.crAckConfig.pasteZoneBottomPad,
    );
    final timeout = _pasteBaselineClearBudget();
    if (hit == null ||
        composerRow < 0 ||
        hit.row != composerRow ||
        timeout <= Duration.zero) {
      return hit;
    }
    final deadline = DateTime.now().add(timeout);
    while (true) {
      if (hit == null || hit.row < composerRow) return hit;
      if (_isAborted() || !DateTime.now().isBefore(deadline)) return hit;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return hit;
      await _waitForPaint(_slice(remaining));
      await _surface.sync();
      hit = locatePasteAck(needle);
    }
  }

  Duration extraSettleForLength(String text) {
    final over = text.length - 2000;
    if (over <= 0) return Duration.zero;
    return Duration(milliseconds: (over * 0.05).round().clamp(0, 2000));
  }

  Duration pastePollBudget(String text) {
    final over = text.length - 2000;
    if (over <= 0) return _config.timing.pollTimeout;
    final extraMs = (over * 0.5).round().clamp(0, 15000);
    return _config.timing.pollTimeout + Duration(milliseconds: extraMs);
  }

  Duration _pasteBaselineClearBudget() {
    final timeout = _config.timing.pollTimeout;
    if (timeout <= Duration.zero) return Duration.zero;
    const cap = Duration(seconds: 1);
    return timeout < cap ? timeout : cap;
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
