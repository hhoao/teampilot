import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

import '../acp/acp_frame_logger.dart';

/// [ByteTransport] decorator that taps ACP NDJSON traffic into an
/// [AcpFrameLogger] without altering the bytes it forwards.
///
/// One wrapper covers local pipe and SSH transports because both reach the
/// agent through the same [ByteTransport] seam. Tapping is gated by
/// [AcpFrameLogger.mirrorToLog]: when the log viewer's ACP toggle is off the
/// transport forwards bytes untouched and does no per-frame UTF-8 decoding or
/// secret redaction. A multi-MB `session/load` replay otherwise pays that cost
/// for frames the seat drops before it ever looks at them.
final class AcpFrameLoggingByteTransport implements ByteTransport {
  const AcpFrameLoggingByteTransport(this._inner, this._logger);

  final ByteTransport _inner;
  final AcpFrameLogger _logger;

  @override
  Future<ByteChannel> open(SpawnPlan plan) async =>
      _AcpFrameLoggingByteChannel(await _inner.open(plan), _logger);
}

final class _AcpFrameLoggingByteChannel
    implements ByteChannel, ProcessBackedByteChannel {
  _AcpFrameLoggingByteChannel(this._inner, this._logger)
    : _input = _tapLines(
        _inner.input,
        _logger.logIncoming,
        enabled: () => _logger.mirrorToLog,
      ) {
    _stderrSubscription = _inner.stderr.listen(
      (chunk) {
        if (!_stderr.isClosed) _stderr.add(chunk);
        if (!_logger.mirrorToLog) {
          _stderrPending.clear();
          return;
        }
        _stderrPending.addAll(chunk);
        _logCompleteLines(_stderrPending, _logger.logStderr);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_stderr.isClosed) _stderr.addError(error, stackTrace);
      },
      onDone: () {
        _logTail(_stderrPending, _logger.logStderr);
        if (!_stderr.isClosed) _stderr.close();
      },
    );
  }

  final ByteChannel _inner;
  final AcpFrameLogger _logger;
  late final Stream<Uint8List> _input;
  late final StreamSubscription<Uint8List> _stderrSubscription;
  final _stderr = StreamController<Uint8List>.broadcast();
  final _outgoingPending = <int>[];
  final _stderrPending = <int>[];

  @override
  Stream<Uint8List> get input => _input;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode => _inner.exitCode;

  /// Forwards the inner channel's process pid so the Resource Manager can still
  /// measure a seat whose bytes are being tapped.
  @override
  int? get pid {
    final inner = _inner;
    return inner is ProcessBackedByteChannel
        ? (inner as ProcessBackedByteChannel).pid
        : null;
  }

  @override
  void write(Uint8List data) {
    _inner.write(data);
    if (!_logger.mirrorToLog) {
      _outgoingPending.clear();
      return;
    }
    _outgoingPending.addAll(data);
    _logCompleteLines(_outgoingPending, _logger.logOutgoing);
  }

  @override
  Future<void> closeInput() => _inner.closeInput();

  @override
  Future<void> close() async {
    await _stderrSubscription.cancel();
    if (!_stderr.isClosed) await _stderr.close();
    await _inner.close();
  }
}

/// Forwards [source] unchanged while reporting every complete newline-terminated
/// line (bytes decoded as UTF-8) to [onLine].
Stream<Uint8List> _tapLines(
  Stream<Uint8List> source,
  void Function(String line) onLine, {
  required bool Function() enabled,
}) {
  final pending = <int>[];
  return source.transform(
    StreamTransformer<Uint8List, Uint8List>.fromHandlers(
      handleData: (chunk, sink) {
        sink.add(chunk);
        if (!enabled()) {
          pending.clear();
          return;
        }
        pending.addAll(chunk);
        _logCompleteLines(pending, onLine);
      },
      handleDone: (sink) {
        if (enabled()) {
          _logTail(pending, onLine);
        } else {
          pending.clear();
        }
        sink.close();
      },
      handleError: (error, stackTrace, sink) =>
          sink.addError(error, stackTrace),
    ),
  );
}

/// Emits and removes the leading complete lines of [pending].
///
/// A trailing `\r` is dropped so CRLF transports log the same frame text as LF.
void _logCompleteLines(List<int> pending, void Function(String line) onLine) {
  var start = 0;
  for (var i = 0; i < pending.length; i++) {
    if (pending[i] != 0x0A) continue;
    var end = i;
    if (end > start && pending[end - 1] == 0x0D) end--;
    onLine(utf8.decode(pending.sublist(start, end), allowMalformed: true));
    start = i + 1;
  }
  if (start > 0) pending.removeRange(0, start);
}

/// Logs a final unterminated line when the stream ends.
void _logTail(List<int> pending, void Function(String line) onLine) {
  if (pending.isEmpty) return;
  onLine(utf8.decode(pending, allowMalformed: true));
  pending.clear();
}
