import 'dart:async';

import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

final class ScriptedTuiSurface implements TuiSurface {
  ScriptedTuiSurface.fromRows(List<String> lines, {int cursorRow = -1})
    : grid = _ScriptedGrid.fromRows(lines, cursorRow: cursorRow);

  ScriptedTuiSurface(this.grid);

  @override
  TuiGrid grid;

  final fed = <List<int>>[];
  int syncCalls = 0;
  Future<void> Function()? onPaint;
  Future<void> Function()? onPaintWait;
  final _paintWaiters = <Completer<void>>[];

  @override
  void feed(List<int> bytes) => fed.add(List<int>.of(bytes));

  @override
  Future<void> sync() async {
    syncCalls++;
  }

  @override
  Future<void> painted({required Duration timeout}) async {
    if (timeout <= Duration.zero) return;
    final callback = onPaintWait;
    if (callback != null) {
      await callback();
      return;
    }
    final waiter = Completer<void>();
    _paintWaiters.add(waiter);
    try {
      await waiter.future.timeout(timeout, onTimeout: () {});
    } finally {
      _paintWaiters.remove(waiter);
    }
  }

  void paint() {
    final callback = onPaint;
    if (callback != null) {
      callback();
    }
    for (final waiter in List<Completer<void>>.of(_paintWaiters)) {
      if (!waiter.isCompleted) waiter.complete();
    }
    _paintWaiters.clear();
  }

  void show(List<String> lines, {int cursorRow = -1}) {
    grid = _ScriptedGrid.fromRows(lines, cursorRow: cursorRow);
    paint();
  }
}

final class _ScriptedGrid implements TuiGrid {
  _ScriptedGrid(this.rowsData, this.flagsData, this.cursorRow);

  factory _ScriptedGrid.fromRows(List<String> lines, {int cursorRow = -1}) {
    final width = lines.fold<int>(0, (max, line) {
      var displayWidth = 0;
      for (final cp in line.runes) {
        displayWidth += cp > 0x7f ? 2 : 1;
      }
      return displayWidth > max ? displayWidth : max;
    });
    final rows = <List<int>>[];
    final flags = <List<int>>[];
    for (final line in lines) {
      final cells = List<int>.filled(width, 0x20);
      final cellFlags = List<int>.filled(width, 0);
      var col = 0;
      for (final cp in line.runes) {
        final wide = cp > 0x7f;
        if (col + (wide ? 2 : 1) > width) break;
        cells[col] = cp;
        if (wide) cellFlags[col + 1] = 1 << 5;
        col += wide ? 2 : 1;
      }
      rows.add(cells);
      flags.add(cellFlags);
    }
    return _ScriptedGrid(rows, flags, cursorRow);
  }

  final List<List<int>> rowsData;
  final List<List<int>> flagsData;

  @override
  final int cursorRow;

  @override
  int get rows => rowsData.length;

  @override
  int get columns => rowsData.isEmpty ? 0 : rowsData.first.length;

  @override
  int codepointAt(int row, int col) =>
      row < 0 || row >= rows || col < 0 || col >= columns
      ? 0
      : rowsData[row][col];

  @override
  int flagsAt(int row, int col) =>
      row < 0 || row >= rows || col < 0 || col >= columns
      ? 0
      : flagsData[row][col];
}
