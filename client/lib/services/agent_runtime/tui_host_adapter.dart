import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_alacritty/flutter_alacritty.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_tui/teampilot_agent_tui.dart';

import '../terminal/terminal_session.dart';

final class TerminalSessionByteChannel implements ByteChannel {
  TerminalSessionByteChannel(this._session)
    : _input = StreamController<Uint8List>(sync: true),
      _stderr = StreamController<Uint8List>(),
      _exit = Completer<int>() {
    _releaseFeed = _session.claimTerminalFeed();
    _outputSubscription = _session.rawPtyOutput.listen(
      _input.add,
      onError: _fail,
    );
    _exitSubscription = _session.processExitCodes.listen(_completeExit);
    _errorSubscription = _session.processErrors.listen(
      (error) => _fail(error, StackTrace.current),
    );
  }

  final TerminalSession _session;
  final StreamController<Uint8List> _input;
  final StreamController<Uint8List> _stderr;
  final Completer<int> _exit;
  late final StreamSubscription<Uint8List> _outputSubscription;
  late final StreamSubscription<int> _exitSubscription;
  late final StreamSubscription<Object> _errorSubscription;
  late final VoidCallback _releaseFeed;
  bool _inputClosed = false;
  bool _closed = false;
  int inputCloseCalls = 0;
  int closeCalls = 0;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    if (_closed || _inputClosed) {
      throw StateError('TUI byte channel input is closed');
    }
    _session.writeTuiInput(data);
  }

  void _completeExit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  void _fail(Object error, StackTrace stackTrace) {
    if (!_exit.isCompleted) {
      _exit.completeError(error, stackTrace);
    }
  }

  @override
  Future<void> closeInput() async {
    if (_inputClosed) return;
    _inputClosed = true;
    inputCloseCalls++;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    closeCalls++;
    _releaseFeed();
    await _outputSubscription.cancel();
    await _exitSubscription.cancel();
    await _errorSubscription.cancel();
    unawaited(_input.close());
    unawaited(_stderr.close());
  }
}

final class TerminalEngineTuiSurface implements TuiSurface {
  TerminalEngineTuiSurface(this._engine);

  final TerminalEngine _engine;
  late final TuiGrid _grid = _TerminalGrid(_engine.grid);

  @override
  TuiGrid get grid => _grid;

  @override
  void feed(List<int> bytes) {
    if (bytes.isEmpty) return;
    _engine.feed(Uint8List.fromList(bytes));
  }

  @override
  Future<void> sync() => _engine.drainForTest();

  @override
  Future<void> painted({required Duration timeout}) async {
    final grid = _engine.grid;
    final generation = grid.generation;
    final completer = Completer<void>();
    void listener() {
      if (grid.generation != generation && !completer.isCompleted) {
        completer.complete();
      }
    }

    _engine.repaint.addListener(listener);
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      return;
    } finally {
      _engine.repaint.removeListener(listener);
    }
  }
}

final class _TerminalGrid implements TuiGrid {
  const _TerminalGrid(this._grid);

  final TerminalGridView _grid;

  @override
  int get rows => _grid.rows;

  @override
  int get columns => _grid.columns;

  @override
  int get cursorRow => _grid.cursorRow;

  @override
  int codepointAt(int row, int col) => _grid.codepointAt(row, col);

  @override
  int flagsAt(int row, int col) => _grid.flagsAt(row, col);
}
