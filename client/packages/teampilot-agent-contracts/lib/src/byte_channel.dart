import 'dart:async';
import 'dart:typed_data';

abstract interface class ByteChannel {
  Stream<Uint8List> get input;
  Stream<Uint8List> get stderr;
  Future<int> get exitCode;
  void write(Uint8List data);

  /// Closes only the process stdin so a one-shot consumer receives EOF.
  ///
  /// Repeated calls are safe and do not close stdout, stderr, or the transport.
  Future<void> closeInput();

  Future<void> close();
}

final class InMemoryByteChannel implements ByteChannel {
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  final written = <Uint8List>[];
  int inputCloseCalls = 0;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) => written.add(Uint8List.fromList(data));

  void emitStdout(Uint8List data) => _input.add(data);

  void emitStderr(Uint8List data) => _stderr.add(data);

  @override
  Future<void> closeInput() async {
    inputCloseCalls++;
  }

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<void> close() async {
    if (!_exit.isCompleted) _exit.complete(0);
    await _input.close();
    await _stderr.close();
  }
}
