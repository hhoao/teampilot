// Extracts captured ACP protocol frames from TeamPilot debug logs into an
// NDJSON fixture corpus.
//
// The log viewer's ACP toggle makes [AcpFrameLogger] mirror every frame to the
// debug log with a `[ACP ←]` / `[ACP →]` / `[ACP !]` prefix. This tool turns a
// directory of those logs into deterministic fixtures plus a shape manifest,
// so parser tests can run against real traffic instead of hand-written frames.
//
// Usage:
//   dart run tool/extract_acp_frames.dart <log-dir> [options]
//
// Options:
//   --out <dir>        Output directory (default: test/fixtures/acp_frames).
//   --per-shape <n>    Keep at most n frames per shape; 0 keeps every unique
//                      frame (default: 1).
//   --no-sanitize      Keep ids, paths, and timestamps verbatim.
//   --no-incoming      Skip `[ACP ←]` frames.
//   --no-outgoing      Skip `[ACP →]` frames.
//
// Output is deterministic: exact duplicates are dropped, frames are sorted
// lexicographically, then the first n of each shape are kept in that order.
// Running it twice on the same logs produces byte-identical files.
import 'dart:convert';
import 'dart:io';

const _incomingMarker = '[ACP ←] ';
const _outgoingMarker = '[ACP →] ';

void main(List<String> args) {
  final options = _Options.parse(args);
  final logDir = Directory(options.logDir);
  if (!logDir.existsSync()) {
    stderr.writeln('log directory not found: ${options.logDir}');
    exitCode = 2;
    return;
  }

  final incoming = <String>[];
  final outgoing = <String>[];
  var malformed = 0;
  var logLines = 0;

  final logs =
      logDir
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.log'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in logs) {
    for (final line in file.readAsLinesSync()) {
      final incomingFrame = _frameAfter(line, _incomingMarker);
      if (incomingFrame != null) {
        logLines++;
        if (options.incoming) {
          if (_isJsonObject(incomingFrame)) {
            incoming.add(incomingFrame);
          } else {
            malformed++;
          }
        }
        continue;
      }
      final outgoingFrame = _frameAfter(line, _outgoingMarker);
      if (outgoingFrame != null) {
        logLines++;
        if (options.outgoing) {
          if (_isJsonObject(outgoingFrame)) {
            outgoing.add(outgoingFrame);
          } else {
            malformed++;
          }
        }
      }
    }
  }

  final outDir = Directory(options.outDir)..createSync(recursive: true);
  final incomingSelection = _select(incoming, options.perShape);
  final outgoingSelection = _select(outgoing, options.perShape);

  _write(outDir, 'incoming.ndjson', incomingSelection.frames, options);
  _write(outDir, 'outgoing.ndjson', outgoingSelection.frames, options);

  final manifest = <String, Object?>{
    'source': 'ACP frames captured by AcpFrameLogger',
    'perShape': options.perShape,
    'sanitized': options.sanitize,
    'logs': logs.map((file) => file.uri.pathSegments.last).toList(),
    'raw': {
      'logLines': logLines,
      'incoming': incoming.length,
      'outgoing': outgoing.length,
      'malformed': malformed,
    },
    'incoming': {
      'frames': incomingSelection.frames.length,
      'unique': incomingSelection.unique,
      'shapes': incomingSelection.shapes,
    },
    'outgoing': {
      'frames': outgoingSelection.frames.length,
      'unique': outgoingSelection.unique,
      'shapes': outgoingSelection.shapes,
    },
  };
  File('${outDir.path}/manifest.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
  );

  stdout
    ..writeln(
      'logs: ${logs.length}, frame lines: $logLines, malformed: $malformed',
    )
    ..writeln(
      'incoming: ${incomingSelection.unique} unique of ${incoming.length}, '
      '${incomingSelection.shapes.length} shapes, '
      'kept ${incomingSelection.frames.length}',
    )
    ..writeln(
      'outgoing: ${outgoingSelection.unique} unique of ${outgoing.length}, '
      '${outgoingSelection.shapes.length} shapes, '
      'kept ${outgoingSelection.frames.length}',
    )
    ..writeln('wrote ${outDir.path}');
}

/// Returns the frame text after [marker], or null when the line has no marker.
String? _frameAfter(String line, String marker) {
  final index = line.indexOf(marker);
  if (index < 0) return null;
  final frame = line.substring(index + marker.length).trim();
  return frame.isEmpty ? null : frame;
}

bool _isJsonObject(String frame) {
  try {
    return jsonDecode(frame) is Map;
  } on FormatException {
    return false;
  }
}

final class _Selection {
  _Selection(this.frames, this.unique, this.shapes);

  final List<String> frames;
  final int unique;
  final Map<String, int> shapes;
}

/// Drops exact duplicates, sorts for determinism, then keeps the first
/// [perShape] frames of each shape (0 keeps everything).
_Selection _select(List<String> raw, int perShape) {
  final unique = raw.toSet().toList()..sort();
  final shapes = <String, int>{};
  final byShape = <String, List<String>>{};
  for (final frame in unique) {
    final key = _shapeKey(frame);
    shapes[key] = (shapes[key] ?? 0) + 1;
    if (perShape == 0) {
      byShape.putIfAbsent(key, () => <String>[]).add(frame);
      continue;
    }
    final bucket = byShape.putIfAbsent(key, () => <String>[]);
    if (bucket.length < perShape) bucket.add(frame);
  }
  final keys = byShape.keys.toList()..sort();
  final frames = <String>[for (final key in keys) ...byShape[key]!];
  final sortedShapes = Map.fromEntries(
    shapes.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
  );
  return _Selection(frames, unique.length, sortedShapes);
}

/// A stable grouping key: what a parser actually branches on.
String _shapeKey(String frame) {
  final decoded = jsonDecode(frame);
  if (decoded is! Map) return 'non-object';
  final method = decoded['method'];
  final params = decoded['params'];
  final update = params is Map ? params['update'] : null;
  if (update is! Map) return 'method:${method ?? 'response'}';
  final content = update['content'];
  final types = content is List
      ? (content
                .whereType<Map>()
                .map((entry) => entry['type'])
                .whereType<String>()
                .toSet()
                .toList()
              ..sort())
            .join('+')
      : '';
  return [
    update['sessionUpdate'] ?? '?',
    update['status'] ?? '-',
    update['kind'] ?? '-',
    types.isEmpty ? '-' : types,
  ].join('|');
}

void _write(
  Directory outDir,
  String name,
  List<String> frames,
  _Options options,
) {
  final buffer = StringBuffer();
  for (final frame in frames) {
    buffer.writeln(options.sanitize ? _sanitize(frame) : frame);
  }
  File('${outDir.path}/$name').writeAsStringSync(buffer.toString());
}

final _uuid = RegExp(
  r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
);
final _hexId = RegExp(r'\b[0-9a-f]{32}\b');
final _toolCallId = RegExp(r'\bcall_[0-9A-Za-z_]+');
final _isoTimestamp = RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z');
final _homePath = RegExp(r'/(?:home|Users)/[^/"]+');

/// Normalizes machine- and session-specific values so the fixture is portable
/// and regenerating it on another machine does not churn the diff.
///
/// Substitution is by first appearance, so ids that refer to the same entity
/// stay equal to each other.
String _sanitize(String frame) {
  final uuids = <String, String>{};
  final hexes = <String, String>{};
  final toolCalls = <String, String>{};
  var nextUuid = 0;
  var nextHex = 0;
  var nextToolCall = 0;

  var result = frame.replaceAll(_homePath, '/home/dev');
  result = result.replaceAllMapped(_isoTimestamp, (_) {
    return '2026-01-01T00:00:00.000Z';
  });
  result = result.replaceAllMapped(_uuid, (match) {
    final value = match.group(0)!;
    return uuids.putIfAbsent(
      value,
      () =>
          '00000000-0000-4000-8000-${(nextUuid++).toString().padLeft(12, '0')}',
    );
  });
  result = result.replaceAllMapped(_hexId, (match) {
    final value = match.group(0)!;
    return hexes.putIfAbsent(
      value,
      () => (nextHex++).toString().padLeft(32, '0'),
    );
  });
  result = result.replaceAllMapped(_toolCallId, (match) {
    final value = match.group(0)!;
    return toolCalls.putIfAbsent(
      value,
      () => 'call_test_${(nextToolCall++).toString().padLeft(3, '0')}',
    );
  });
  return result;
}

final class _Options {
  _Options({
    required this.logDir,
    required this.outDir,
    required this.perShape,
    required this.sanitize,
    required this.incoming,
    required this.outgoing,
  });

  final String logDir;
  final String outDir;
  final int perShape;
  final bool sanitize;
  final bool incoming;
  final bool outgoing;

  static _Options parse(List<String> args) {
    var logDir = Directory.current.path;
    var outDir = 'test/fixtures/acp_frames';
    var perShape = 1;
    var sanitize = true;
    var incoming = true;
    var outgoing = true;
    String? positional;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--out') {
        outDir = args[++i];
      } else if (arg == '--per-shape') {
        perShape = int.parse(args[++i]);
      } else if (arg == '--no-sanitize') {
        sanitize = false;
      } else if (arg == '--no-incoming') {
        incoming = false;
      } else if (arg == '--no-outgoing') {
        outgoing = false;
      } else if (arg.startsWith('--')) {
        stderr.writeln('unknown option: $arg');
        exit(2);
      } else {
        positional = arg;
      }
    }
    if (positional != null) logDir = positional;
    return _Options(
      logDir: logDir,
      outDir: outDir,
      perShape: perShape,
      sanitize: sanitize,
      incoming: incoming,
      outgoing: outgoing,
    );
  }
}
