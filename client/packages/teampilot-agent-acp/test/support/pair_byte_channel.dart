import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Bridges one side of an `acpd_test` in-memory transport pair into a
/// contracts [ByteChannel]. No process, socket, or SSH is involved.
final class PairByteChannel implements ByteChannel {
  PairByteChannel(this._peer) {
    _sub = _peer.incoming.listen(
      (frame) {
        if (!_input.isClosed) {
          _input.add(Uint8List.fromList(utf8.encode(frame.toLine())));
        }
      },
      onDone: () {
        if (!_input.isClosed) _input.close();
        if (!_stderr.isClosed) _stderr.close();
        finish(0);
      },
    );
  }

  final acpd.Transport _peer;
  late final StreamSubscription<acpd.TransportFrame> _sub;
  final _input = StreamController<Uint8List>.broadcast();
  final _stderr = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void write(Uint8List data) {
    if (_closed) return;
    _peer.send(acpd.decodeFrame(utf8.decode(data)));
  }

  /// Completes the exit future independently of transport EOF so tests can
  /// drive exit and close signals in isolation.
  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<void> closeInput() async {
    throw UnsupportedError('ACP byte channels do not support stdin half-close');
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    if (!_input.isClosed) await _input.close();
    if (!_stderr.isClosed) await _stderr.close();
    finish(0);
  }
}
