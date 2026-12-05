import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:acpd/acpd.dart' as acpd;
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_acp/teampilot_agent_acp.dart';
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';

/// Regression corpus for ACP frame parsing.
///
/// `test/fixtures/acp_frames/` holds frames captured from a real agent session
/// (see `tool/extract_acp_frames.dart`), one per distinct frame shape. Tests
/// here pin the framing and decode contract against that traffic instead of
/// hand-written frames, so a change to `AcpByteChannelTransport`, `acpd`, or
/// `SessionUpdateNotification` that would break a real agent shows up here.
///
/// The fixtures are sanitized and deterministic: regenerating them from the
/// same logs produces byte-identical files.
const _fixtureDir = 'test/fixtures/acp_frames';

List<String> _frames(String name) => File('$_fixtureDir/$name')
    .readAsLinesSync()
    .where((line) => line.trim().isNotEmpty)
    .toList(growable: false);

Map<String, Object?> _manifest() =>
    jsonDecode(File('$_fixtureDir/manifest.json').readAsStringSync())
        as Map<String, Object?>;

Map<String, Object?> _decode(String line) =>
    jsonDecode(line) as Map<String, Object?>;

/// The grouping key used by the extractor: what a parser branches on.
String _shapeKey(Map<String, Object?> frame) {
  final params = frame['params'];
  final update = params is Map ? params['update'] : null;
  if (update is! Map) return 'method:${frame['method'] ?? 'response'}';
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

/// Replays [bytes] through the production adapter, delivering them in
/// [chunkSize] slices like a real pipe would.
Future<List<acpd.TransportFrame>> _replay(
  List<int> bytes, {
  int chunkSize = 4096,
}) async {
  final data = Uint8List.fromList(bytes);
  final channel = InMemoryByteChannel();
  final transport = AcpByteChannelTransport(channel);
  final frames = transport.incoming.toList();
  for (var offset = 0; offset < data.length; offset += chunkSize) {
    final end = offset + chunkSize < data.length
        ? offset + chunkSize
        : data.length;
    channel.emitStdout(Uint8List.sublistView(data, offset, end));
  }
  await channel.close();
  return frames;
}

void main() {
  final incoming = _frames('incoming.ndjson');
  final outgoing = _frames('outgoing.ndjson');

  group('ACP frame corpus', () {
    test('matches the manifest', () {
      final manifest = _manifest();
      final recorded = manifest['incoming']! as Map<String, Object?>;
      final recordedOut = manifest['outgoing']! as Map<String, Object?>;

      expect(incoming, hasLength(recorded['frames']));
      expect(outgoing, hasLength(recordedOut['frames']));

      final shapes = incoming.map((line) => _shapeKey(_decode(line))).toSet();
      expect(shapes, (recorded['shapes']! as Map).keys.toSet());
    });

    test('has no duplicate frames', () {
      expect(incoming.toSet(), hasLength(incoming.length));
    });

    test('is sanitized', () {
      // The extractor rewrites home directories to /home/dev. A machine path
      // means someone regenerated with --no-sanitize.
      final machinePath = RegExp(r'/(?:home|Users)/(?!dev(?:/|"))[^/"]+');
      for (final line in [...incoming, ...outgoing]) {
        expect(
          machinePath.hasMatch(line),
          isFalse,
          reason: 'unsanitized path in: ${line.substring(0, 120)}',
        );
      }
    });

    test('every frame decodes into one JSON-RPC message', () {
      for (final line in [...incoming, ...outgoing]) {
        final frame = acpd.TransportFrame.decode(line);
        expect(
          frame,
          isA<acpd.SingleTransportFrame>(),
          reason: 'not a single frame: ${line.substring(0, 120)}',
        );
        expect(frame.messages, hasLength(1));
      }
    });

    test('every session/update parses into a typed update', () {
      var typed = 0;
      for (final line in incoming) {
        final frame = _decode(line);
        if (frame['method'] != 'session/update') continue;
        final params = Map<String, Object?>.from(frame['params']! as Map);
        final update = acpd.SessionUpdateNotification.fromJson(params);
        expect(update.sessionId, isNotEmpty);
        typed++;
      }
      // The corpus is meant to cover the update kinds the app renders.
      expect(typed, greaterThanOrEqualTo(10));
    });

    test('covers the update kinds the UI depends on', () {
      final kinds = <String>{};
      for (final line in incoming) {
        final frame = _decode(line);
        if (frame['method'] != 'session/update') continue;
        final update = (frame['params']! as Map)['update']! as Map;
        kinds.add(update['sessionUpdate']! as String);
      }
      expect(
        kinds,
        containsAll(<String>[
          'agent_message_chunk',
          'agent_thought_chunk',
          'tool_call',
          'tool_call_update',
          'session_info_update',
          'user_message_chunk',
          'usage_update',
          'available_commands_update',
        ]),
      );
    });
  });

  group('byte replay', () {
    test(
      'replays the corpus in order through the production adapter',
      () async {
        final bytes = utf8.encode('${incoming.join('\n')}\n');
        final frames = await _replay(bytes);

        expect(frames, hasLength(incoming.length));
        for (var i = 0; i < frames.length; i++) {
          expect(
            jsonDecode(frames[i].toWire()),
            equals(_decode(incoming[i])),
            reason: 'frame $i changed in transit',
          );
        }
      },
    );

    test('chunk boundaries do not change the result', () async {
      final slice = incoming.take(3).toList(growable: false);
      final bytes = utf8.encode('${slice.join('\n')}\n');
      final expected = [for (final line in slice) _decode(line)];

      for (final chunkSize in <int>[1, 2, 3, 7, 64, 4096]) {
        final frames = await _replay(bytes, chunkSize: chunkSize);
        expect(
          frames.map((frame) => jsonDecode(frame.toWire())).toList(),
          equals(expected),
          reason: 'chunk size $chunkSize changed the frames',
        );
      }
    });

    test('a final frame without a newline is still delivered', () async {
      final line = outgoing.single;
      final frames = await _replay(utf8.encode(line));
      expect(frames, hasLength(1));
      expect(jsonDecode(frames.single.toWire()), equals(_decode(line)));
    });

    test('blank lines are skipped', () async {
      final line = outgoing.single;
      final frames = await _replay(utf8.encode('\n\n$line\n\n'));
      expect(frames, hasLength(1));
    });

    test('CRLF is accepted', () async {
      final line = outgoing.single;
      final frames = await _replay(utf8.encode('$line\r\n'));
      expect(frames, hasLength(1));
      expect(jsonDecode(frames.single.toWire()), equals(_decode(line)));
    });

    test('malformed JSON becomes a malformed frame, not an error', () async {
      final frames = await _replay(
        utf8.encode('{"jsonrpc":"2.0","id":1,\n${outgoing.single}\n'),
      );
      expect(frames, hasLength(2));
      expect(frames.first, isA<acpd.MalformedTransportFrame>());
      expect(
        (frames.first as acpd.MalformedTransportFrame).error.code,
        acpd.ErrorCode.parseError.code,
      );
      expect(frames.last, isA<acpd.SingleTransportFrame>());
    });

    test('a JSON-RPC batch keeps its batch boundary', () async {
      final request = jsonDecode(outgoing.single) as Map<String, Object?>;
      final batch = jsonEncode([request, request]);
      final frames = await _replay(utf8.encode('$batch\n'));
      expect(frames, hasLength(1));
      expect(frames.single, isA<acpd.BatchTransportFrame>());
      expect((frames.single as acpd.BatchTransportFrame).batch.length, 2);
    });
  });
}
