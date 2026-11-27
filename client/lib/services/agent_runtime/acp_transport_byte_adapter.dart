import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../../cubits/session/acp/acp_transport_wiring.dart';
import '../acp/acp_transport.dart';

final class AcpTransportByteTransport implements ByteTransport {
  const AcpTransportByteTransport(this.starter);

  final AcpTransportStarter starter;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async {
    final started = await starter(
      argv: [plan.executable, ...plan.arguments],
      env: plan.environment,
      workingDirectory: plan.workingDirectory,
    );
    return _AcpTransportByteChannel(started.transport, started.processExitCode);
  }
}

final class _AcpTransportByteChannel implements ByteChannel {
  _AcpTransportByteChannel(this._transport, Future<int>? processExitCode)
    : _exitCode = Completer<int>() {
    if (processExitCode != null) {
      processExitCode.then(
        (code) {
          if (!_exitCode.isCompleted) _exitCode.complete(code);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!_exitCode.isCompleted) {
            _exitCode.completeError(error, stackTrace);
          }
        },
      );
    }
  }

  final AcpTransport _transport;
  final Completer<int> _exitCode;
  bool _closed = false;

  @override
  Stream<Uint8List> get input => _transport.input;

  @override
  Stream<Uint8List> get stderr =>
      _transport.stderr.map((chunk) => Uint8List.fromList(chunk));

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void write(Uint8List data) {
    if (_closed) throw StateError('ACP transport is closed');
    _transport.write(utf8.decode(data));
  }

  @override
  Future<void> closeInput() async {
    // ACP agents use protocol-level shutdown; the exec channel carries no EOF
    // until close() tears the whole transport down.
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _transport.close();
    } finally {
      if (!_exitCode.isCompleted) _exitCode.complete(-1);
    }
  }
}
