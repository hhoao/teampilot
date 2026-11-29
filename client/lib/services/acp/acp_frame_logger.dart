import 'dart:collection';
import 'dart:convert';

import '../../utils/logging/logger_utils.dart';

/// Which channel a logged frame traveled on.
enum AcpFrameDirection { outgoing, incoming, stderr }

/// Ring-buffered logger for ACP protocol frames.
///
/// Keeps the last [_maxEntries] frames per direction for diagnostics
/// (secrets redacted before storing) and mirrors each entry to [AppLogger]
/// debug output when [mirrorToLog] is true.
///
/// Mirroring is off by default: protocol frames (`session/update`,
/// `available_commands_update`, …) are high-volume and drown out app logs.
/// Turn it on at runtime with the log viewer's ACP toggle (persisted), or
/// compile it in with `--dart-define=ACP_FRAME_LOG=true`.
class AcpFrameLogger {
  /// Compile-time opt-in (`--dart-define=ACP_FRAME_LOG=true`). When true,
  /// mirroring stays on regardless of the persisted toggle (CI / headless).
  static const bool compileTimeEnabled = bool.fromEnvironment('ACP_FRAME_LOG');

  /// Process-wide mirror switch, driven by the persisted user setting (log
  /// viewer toggle) and [compileTimeEnabled]. Read at log time so a toggle
  /// also affects already-running ACP sessions.
  static bool mirrorEnabled = compileTimeEnabled;

  /// Whether mirroring should be on for a persisted [setting].
  static bool resolveEnabled(bool setting) => compileTimeEnabled || setting;

  AcpFrameLogger({bool? mirrorToLog}) : _mirrorOverride = mirrorToLog;

  final bool? _mirrorOverride;

  /// Whether this logger mirrors frames to [AppLogger] (console + disk log).
  /// Defaults to the process-wide [mirrorEnabled]; tests can override.
  bool get mirrorToLog => _mirrorOverride ?? mirrorEnabled;

  static const int _maxEntries = 200;

  /// JSON-RPC frames carry quoted keys (`"API_KEY": "…"`); agent stderr
  /// lines carry the env form (`API_KEY=…`). Both are redacted before anything
  /// is buffered or mirrored to disk. Key matching is generic so new providers
  /// do not need brand-specific exceptions.
  static final _jsonKeyPattern = RegExp(r'"((?:\\.|[^"\\])*)"\s*:\s*');
  static final _envAssignmentPattern = RegExp(
    r'(?<![A-Za-z0-9_])((?:export\s+)?[A-Za-z_][A-Za-z0-9_]*)\s*=\s*',
  );

  final ListQueue<String> _outgoing = ListQueue<String>();
  final ListQueue<String> _incoming = ListQueue<String>();
  final ListQueue<String> _stderr = ListQueue<String>();

  /// Logs a frame (JSON-RPC message) sent to the agent.
  void logOutgoing(String frame) => _record(_outgoing, 'ACP →', _redact(frame));

  /// Logs a frame (JSON-RPC message) received from the agent.
  void logIncoming(String frame) => _record(_incoming, 'ACP ←', _redact(frame));

  /// Logs one stderr line from the agent.
  void logStderr(String line) => _record(_stderr, 'ACP !', _redact(line));

  /// Returns buffered entries, oldest first.
  ///
  /// Without [direction], entries from all channels are combined
  /// (insertion order per channel is preserved but channels interleave).
  List<String> snapshot({AcpFrameDirection? direction}) {
    switch (direction) {
      case AcpFrameDirection.outgoing:
        return List<String>.of(_outgoing);
      case AcpFrameDirection.incoming:
        return List<String>.of(_incoming);
      case AcpFrameDirection.stderr:
        return List<String>.of(_stderr);
      case null:
        return [
          ...List<String>.of(_outgoing),
          ...List<String>.of(_incoming),
          ...List<String>.of(_stderr),
        ];
    }
  }

  void _record(ListQueue<String> buffer, String tag, String text) {
    buffer.addLast(text);
    while (buffer.length > _maxEntries) {
      buffer.removeFirst();
    }
    if (mirrorToLog) {
      AppLogger.instance.d('[$tag] $text');
    }
  }

  static String _redact(String text) =>
      _redactEnvSecrets(_redactJsonSecrets(text));

  static String _redactJsonSecrets(String text) {
    final output = StringBuffer();
    var cursor = 0;
    for (final match in _jsonKeyPattern.allMatches(text)) {
      if (match.start < cursor) continue;
      final rawKey = match.group(1)!;
      final key = _decodeJsonKey(rawKey);
      if (!_isSecretKey(key)) continue;
      final valueStart = match.end;
      final valueEnd = _jsonValueEnd(text, valueStart);
      output
        ..write(text.substring(cursor, valueStart))
        ..write('"[REDACTED]"');
      cursor = valueEnd;
    }
    output.write(text.substring(cursor));
    return output.toString();
  }

  static String _decodeJsonKey(String raw) {
    try {
      final decoded = jsonDecode('"$raw"');
      return decoded is String ? decoded : raw;
    } on FormatException {
      return raw;
    }
  }

  static int _jsonValueEnd(String text, int start) {
    if (start >= text.length) return start;
    final first = text[start];
    if (first == '"') return _quotedValueEnd(text, start);
    if (first == '{' || first == '[') return _balancedValueEnd(text, start);
    var end = start;
    while (end < text.length) {
      final code = text.codeUnitAt(end);
      if (code == 44 || code == 93 || code == 125 || _isWhitespace(code)) {
        break;
      }
      end++;
    }
    return end;
  }

  static String _redactEnvSecrets(String text) {
    final output = StringBuffer();
    var cursor = 0;
    for (final match in _envAssignmentPattern.allMatches(text)) {
      if (match.start < cursor) continue;
      final key = match.group(1)!;
      if (!_isSecretKey(key)) continue;
      final valueStart = match.end;
      var valueEnd = valueStart;
      if (valueStart < text.length) {
        final first = text[valueStart];
        if (first == '"' || first == "'") {
          valueEnd = _quotedValueEnd(text, valueStart);
        } else if (first == '{' || first == '[') {
          valueEnd = _balancedValueEnd(text, valueStart);
        } else {
          while (valueEnd < text.length &&
              !_isWhitespace(text.codeUnitAt(valueEnd))) {
            valueEnd++;
          }
          // Authorization=Bearer <token> is a common logged header form.
          if (key.toUpperCase().endsWith('AUTHORIZATION') &&
              valueEnd < text.length) {
            final bearer = RegExp(r'^Bearer\s+\S+', caseSensitive: false);
            final match = bearer.firstMatch(text.substring(valueStart));
            if (match != null) valueEnd = valueStart + match.end;
          }
        }
      }
      output
        ..write(text.substring(cursor, valueStart))
        ..write('[REDACTED]');
      cursor = valueEnd;
    }
    output.write(text.substring(cursor));
    return output.toString();
  }

  static int _quotedValueEnd(String text, int start) {
    final quote = text.codeUnitAt(start);
    var escaped = false;
    for (var i = start + 1; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (escaped) {
        escaped = false;
      } else if (code == 92) {
        escaped = true;
      } else if (code == quote) {
        return i + 1;
      }
    }
    return text.length;
  }

  static int _balancedValueEnd(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (code == 92) {
          escaped = true;
        } else if (code == 34) {
          inString = false;
        }
        continue;
      }
      if (code == 34) {
        inString = true;
      } else if (code == 123 || code == 91) {
        depth++;
      } else if (code == 125 || code == 93) {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    return text.length;
  }

  static bool _isWhitespace(int code) =>
      code == 9 ||
      code == 10 ||
      code == 11 ||
      code == 12 ||
      code == 13 ||
      code == 32;

  static bool _isSecretKey(String key) {
    final separated = key.replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (match) => '${match.group(1)}_${match.group(2)}',
    );
    final normalized = separated
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (normalized.isEmpty) return false;
    final parts = normalized.split('_');

    // Match semantic key segments rather than arbitrary substrings, keeping
    // diagnostics such as maxTokens, tokenCount, authStatus and SSH_AUTH_SOCK.
    if (parts.contains('KEY') ||
        normalized.contains('APIKEY') ||
        RegExp(
          r'(?:API|ACCESS|PRIVATE|SIGNING|ENCRYPTION)KEY$',
        ).hasMatch(normalized)) {
      return true;
    }
    if (normalized.endsWith('TOKEN')) return true;
    if (parts.contains('SECRET') || normalized.endsWith('SECRET')) return true;
    if (parts.contains('PASSWORD') ||
        normalized.endsWith('PASSWORD') ||
        parts.contains('PASSWD')) {
      return true;
    }
    if (parts.contains('CREDENTIAL') || parts.contains('CREDENTIALS')) {
      return true;
    }
    if (parts.contains('AUTHORIZATION')) return true;
    if (normalized == 'AUTH' ||
        normalized == 'PASS' ||
        normalized == 'PWD' ||
        normalized.contains('AUTHCONTENT') ||
        (parts.contains('AUTH') &&
            (parts.contains('CONTENT') || parts.contains('DATA')))) {
      return true;
    }
    return false;
  }
}
