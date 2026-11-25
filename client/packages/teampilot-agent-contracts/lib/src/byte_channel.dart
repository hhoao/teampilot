import 'dart:async';
import 'dart:typed_data';

abstract interface class ByteChannel {
  Stream<Uint8List> get input;
  Stream<Uint8List> get stderr;
  Future<int> get exitCode;
  void write(Uint8List data);
  Future<void> close();
}

final class InMemoryByteChannel implements ByteChannel {
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  final written = <Uint8List>[];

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
