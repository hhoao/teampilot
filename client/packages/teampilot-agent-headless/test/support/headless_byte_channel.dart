import 'dart:async';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

final class HeadlessByteChannel implements ByteChannel {
  final _stdout = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  final written = <Uint8List>[];

  int closeInputCalls = 0;
  int closeCalls = 0;
  Object? writeError;
  Object? closeInputError;
  Completer<void>? closeInputGate;
  Object? closeError;

  @override
  Stream<Uint8List> get input => _stdout.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    final error = writeError;
    if (error != null) throw error;
    written.add(Uint8List.fromList(data));
  }

  @override
  Future<void> closeInput() async {
    closeInputCalls++;
    final gate = closeInputGate;
    if (gate != null) await gate.future;
    final error = closeInputError;
    if (error != null) throw error;
  }

  void emitStdout(List<int> bytes) {
    if (!_stdout.isClosed) _stdout.add(Uint8List.fromList(bytes));
  }

  void emitStderr(List<int> bytes) {
    if (!_stderr.isClosed) _stderr.add(Uint8List.fromList(bytes));
  }

  void failStdout(Object error) {
    if (!_stdout.isClosed) _stdout.addError(error);
  }

  void failStderr(Object error) {
    if (!_stderr.isClosed) _stderr.addError(error);
  }

  void failExit(Object error) {
    if (!_exit.isCompleted) _exit.completeError(error);
  }

  Future<void> finish(int code) async {
    if (!_stdout.isClosed) await _stdout.close();
    if (!_stderr.isClosed) await _stderr.close();
    if (!_exit.isCompleted) _exit.complete(code);
  }

  bool get hasListeners => _stdout.hasListener || _stderr.hasListener;

  @override
  Future<void> close() async {
    closeCalls++;
    await finish(0);
    final error = closeError;
    if (error != null) throw error;
  }
}
