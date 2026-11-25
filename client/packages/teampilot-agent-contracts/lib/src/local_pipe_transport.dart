import 'dart:typed_data';

import 'byte_channel.dart';
import 'byte_transport.dart';
import 'process_starter.dart';
import 'transport_launch_spec.dart';

final class LocalPipeTransport implements ByteTransport {
  LocalPipeTransport(this._starter);

  final ProcessStarter _starter;

  @override
  Future<ByteChannel> open(TransportLaunchSpec spec) async {
    final io = await _starter.start(
      executable: spec.executable,
      arguments: spec.arguments,
      environment: spec.environment,
      workingDirectory: spec.workingDirectory,
    );
    return _ProcessByteChannel(io);
  }
}

final class _ProcessByteChannel implements ByteChannel {
  _ProcessByteChannel(this._io);

  final ProcessIo _io;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _io.stdout;

  @override
  Stream<Uint8List> get stderr => _io.stderr;

  @override
  Future<int> get exitCode => _io.exitCode;

  @override
  void write(Uint8List data) {
    if (!_closed) _io.write(data);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _io.close();
  }
}
