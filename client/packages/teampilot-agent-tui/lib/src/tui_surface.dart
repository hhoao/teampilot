/// Pure grid view consumed by TUI probes. The host adapter owns cell storage.
abstract interface class TuiGrid {
  int get rows;
  int get columns;
  int get cursorRow;
  int codepointAt(int row, int col);
  int flagsAt(int row, int col);
}

/// Display side of one TUI byte stream.
///
/// Implementations may wrap a terminal engine, but this package never imports
/// that engine. [painted] must complete on the next paint or after [timeout].
abstract interface class TuiSurface {
  TuiGrid get grid;
  void feed(List<int> bytes);
  Future<void> sync();
  Future<void> painted({required Duration timeout});
}
