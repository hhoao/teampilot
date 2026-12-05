import 'dart:typed_data';

import 'byte_channel.dart';
import 'byte_transport.dart';
import 'process_starter.dart';
import 'spawn_plan.dart';

final class LocalPipeTransport implements ByteTransport {
  LocalPipeTransport(this._starter);

  final ProcessStarter _starter;

  @override
  Future<ByteChannel> open(SpawnPlan spec) async {
    if (spec.channelRequirements.requiresPty) {
      throw StateError('Local pipe transport cannot satisfy a PTY requirement');
    }
    final io = await _starter.start(
      executable: spec.executable,
      arguments: spec.arguments,
      environment: spec.environment,
      workingDirectory: spec.workingDirectory,
    );
    return _ProcessByteChannel(io);
  }
}

final class _ProcessByteChannel
    implements ByteChannel, ProcessBackedByteChannel {
  _ProcessByteChannel(this._io);

  final ProcessIo _io;
  bool _closed = false;
  bool _inputClosed = false;
  Future<void>? _inputCloseFuture;

  @override
  Stream<Uint8List> get input => _io.stdout;

  @override
  Stream<Uint8List> get stderr => _io.stderr;

  @override
  Future<int> get exitCode => _io.exitCode;

  @override
  int? get pid => _io.pid;

  @override
  void write(Uint8List data) {
    if (!_closed) _io.write(data);
  }

  @override
  Future<void> closeInput() {
    if (_closed || _inputClosed) return Future<void>.value();
    return _inputCloseFuture ??= _settleCloseInput(_runCloseInput());
  }

  Future<void> _runCloseInput() async {
    await _io.closeInput();
    _inputClosed = true;
  }

  Future<void> _settleCloseInput(Future<void> future) async {
    try {
      await future;
    } on Object {
      _inputCloseFuture = null;
      rethrow;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _io.close();
  }
}
