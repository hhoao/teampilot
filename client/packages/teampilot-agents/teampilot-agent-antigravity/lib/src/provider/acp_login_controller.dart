import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One live ACP server process used only for the interactive sign-in.
///
/// Kept as an interface so the login protocol is testable without spawning the
/// real `agy_acp_server.par` binary.
abstract interface class AcpLoginChannel {
  Stream<String> get stdoutLines;
  Stream<String> get stderrLines;
  Future<int> get exitCode;
  Future<void> send(Map<String, Object?> message);
  Future<void> close();
}

/// Sign-in failed. [message] is safe to show to the user.
final class AntigravityAcpLoginException implements Exception {
  const AntigravityAcpLoginException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The adapter's stderr banner that carries the OAuth URL.
const _authUrlMarker =
    'Open the following link to authenticate the ACP server:';

/// Extracts the browser URL from the adapter's stderr banner, or null.
Uri? parseAntigravityAuthUrl(String line) {
  final marker = line.indexOf(_authUrlMarker);
  if (marker < 0) return null;
  final raw = line.substring(marker + _authUrlMarker.length).trim();
  return raw.isEmpty ? null : Uri.tryParse(raw);
}

/// Drives `initialize` + `authenticate(oauth-personal)` against the ACP server.
///
/// The server prints the browser authorization URL on stderr and blocks until
/// the browser completes the redirect. [authUrls] forwards every URL it sees so
/// the dialog can show it even when the system browser cannot be launched.
final class AntigravityAcpLoginController {
  AntigravityAcpLoginController({
    required AcpLoginChannel channel,
    Duration initializeTimeout = const Duration(seconds: 60),
    Duration authenticateTimeout = const Duration(minutes: 15),
  }) : _channel = channel,
       _initializeTimeout = initializeTimeout,
       _authenticateTimeout = authenticateTimeout;

  final AcpLoginChannel _channel;
  final Duration _initializeTimeout;
  final Duration _authenticateTimeout;

  final _authUrls = StreamController<Uri>.broadcast();
  final _pending = <int, Completer<Map<String, Object?>>>{};
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  var _nextId = 0;
  var _closed = false;

  /// Browser authorization URLs emitted by the adapter, in arrival order.
  Stream<Uri> get authUrls => _authUrls.stream;

  /// Runs the sign-in. Completes when the adapter confirms authentication;
  /// throws [AntigravityAcpLoginException] on timeout, server error, or exit.
  Future<void> signIn() async {
    _stdoutSub = _channel.stdoutLines.listen(_onStdout);
    _stderrSub = _channel.stderrLines.listen(_onStderr);
    unawaited(
      _channel.exitCode.then((code) {
        if (_closed) return;
        _failAll(
          AntigravityAcpLoginException(
            'Antigravity ACP server exited before the sign-in finished '
            '(code $code).',
          ),
        );
      }),
    );

    await _request('initialize', {
      'protocolVersion': 1,
      'clientCapabilities': <String, Object?>{},
    }, _initializeTimeout);
    await _request('authenticate', {
      'methodId': 'oauth-personal',
    }, _authenticateTimeout);
  }

  /// Releases the process and internal streams. Safe to call twice.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _failAll(const AntigravityAcpLoginException('Sign-in cancelled.'));
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    await _channel.close();
    await _authUrls.close();
  }

  Future<Map<String, Object?>> _request(
    String method,
    Map<String, Object?> params,
    Duration timeout,
  ) {
    final id = ++_nextId;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    unawaited(
      _channel.send({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw AntigravityAcpLoginException(
          'Timed out waiting for the Antigravity ACP server to finish '
          '`$method`.',
        );
      },
    );
  }

  void _onStdout(String line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    final id = decoded['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null) return;
    final error = decoded['error'];
    if (error is Map) {
      final message = error['message'];
      completer.completeError(
        AntigravityAcpLoginException(
          message is String && message.isNotEmpty
              ? message
              : 'Antigravity sign-in failed.',
        ),
      );
      return;
    }
    final result = decoded['result'];
    completer.complete(result is Map ? result.cast<String, Object?>() : {});
  }

  void _onStderr(String line) {
    final uri = parseAntigravityAuthUrl(line);
    if (uri == null || _authUrls.isClosed) return;
    _authUrls.add(uri);
  }

  void _failAll(Object error) {
    final pending = _pending.values.toList(growable: false);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
  }
}

/// Production [AcpLoginChannel] backed by a real child process.
final class ProcessAcpLoginChannel implements AcpLoginChannel {
  ProcessAcpLoginChannel._(this._process, this.stdoutLines, this.stderrLines);

  static Future<ProcessAcpLoginChannel> start({
    required String executable,
    required Map<String, String> environment,
    required String workingDirectory,
  }) async {
    final process = await Process.start(
      executable,
      const ['--uid='],
      environment: environment,
      workingDirectory: workingDirectory,
    );
    final stdoutLines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final stderrLines = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    return ProcessAcpLoginChannel._(process, stdoutLines, stderrLines);
  }

  final Process _process;

  @override
  final Stream<String> stdoutLines;

  @override
  final Stream<String> stderrLines;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Future<void> send(Map<String, Object?> message) async {
    _process.stdin.writeln(jsonEncode(message));
    await _process.stdin.flush();
  }

  @override
  Future<void> close() async {
    _process.kill();
    try {
      await _process.stdin.close();
    } on Object {
      // The process may already be gone.
    }
  }
}
