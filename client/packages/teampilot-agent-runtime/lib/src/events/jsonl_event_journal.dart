import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Append-only JSONL journal with one byte-addressed file per event seat.
///
/// Locks and cursors belong to this journal instance. Appends for one seat are
/// serialized, while different seats can write independently.
final class JsonlEventJournal implements RuntimeEventJournal {
  JsonlEventJournal({
    required this.journalRoot,
    required EventStorage storage,
    required String Function() eventIdGenerator,
    required DateTime Function() clock,
  }) : _storage = storage,
       _eventIdGenerator = eventIdGenerator,
       _clock = clock;

  final String journalRoot;
  final EventStorage _storage;
  final String Function() _eventIdGenerator;
  final DateTime Function() _clock;
  final Map<String, Future<void>> _seatTails = {};
  final Map<String, _SeatCursor> _cursors = {};
  final _codec = const AgentEventCodec();

  /// Joins follow the spelling of [journalRoot]: a POSIX journal root staged
  /// from a Windows control plane must not gain `\` separators.
  p.Context get _context => pathContextForDataRoot(journalRoot);

  static const _tailWindows = <int>[
    4 * 1024,
    64 * 1024,
    256 * 1024,
    1024 * 1024 + 8192,
  ];
  static const _readChunkBytes = 64 * 1024;

  @override
  Future<EventEnvelope> append(EventDraft draft) =>
      _serialized(draft.seat, () => _append(draft));

  Future<EventEnvelope> _append(EventDraft draft) async {
    final path = _fileFor(draft.seat);
    await _storage.ensureDirectory(_context.dirname(path));
    final tail = await _lastSequence(path);
    final cursor = _cursors[path]!;
    if (tail.validBytes < cursor.fileBytes) {
      await _storage.truncate(path, tail.validBytes);
      cursor.fileBytes = tail.validBytes;
      cursor.validBytes = tail.validBytes;
    }
    final sequence = tail.sequence + 1;
    final generatedId = _eventIdGenerator();
    final event = EventEnvelope(
      eventId: generatedId.isEmpty
          ? 'event-$sequence-${_clock().microsecondsSinceEpoch}'
          : generatedId,
      seat: draft.seat,
      agentId: draft.agentId,
      sequence: sequence,
      occurredAt: draft.occurredAt.toUtc(),
      source: draft.source,
      sourceCursor: draft.sourceCursor,
      nativeEventId: draft.nativeEventId,
      payload: draft.payload,
    );
    final line = utf8.encode('${jsonEncode(_codec.encodeEnvelope(event))}\n');
    await _storage.appendBytes(path, line);

    // A failed append must leave the old tail state intact so a retry can
    // still separate a partial final record from the next complete record.
    _noteAppend(path, sequence, line.length);
    return event;
  }

  @override
  Stream<EventEnvelope> replay(
    EventSeatRef seat, {
    int afterSequence = 0,
  }) async* {
    if (afterSequence < 0) {
      throw ArgumentError.value(afterSequence, 'afterSequence');
    }
    final path = _fileFor(seat);
    final stat = await _storage.stat(path);
    if (!stat.exists || !stat.isFile || stat.size <= 0) return;
    final size = stat.size;
    final cursor = _cursors[path];
    var start = 0;
    if (afterSequence > 0 &&
        cursor != null &&
        cursor.fileBytes == size &&
        cursor.lineEndBytes.length >= afterSequence) {
      start = cursor.lineEndBytes[afterSequence - 1];
    }
    if (start >= size) return;
    final activeCursor = cursor ?? _cursors.putIfAbsent(path, _SeatCursor.new);
    await for (final event in _readEvents(
      path,
      seat: seat,
      start: start,
      size: size,
      cursor: activeCursor,
    )) {
      if (event.sequence > afterSequence) yield event;
    }
  }

  @override
  Future<List<EventSeatRef>> seatsForSession(String sessionId) async {
    final sessionDirectory = _context.join(
      journalRoot,
      _pathSegment(sessionId),
    );
    final directoryStat = await _storage.stat(sessionDirectory);
    if (!directoryStat.exists || !directoryStat.isDirectory) return const [];
    final seats = <EventSeatRef>[];
    for (final entry in await _storage.list(sessionDirectory)) {
      if (!entry.stat.isFile ||
          !_context.basename(entry.path).endsWith('.jsonl')) {
        continue;
      }
      if (entry.stat.size <= 0) continue;
      final filename = _context.basename(entry.path);
      final memberId = _fromPathSegment(
        filename.substring(0, filename.length - '.jsonl'.length),
      );
      if (memberId == null || memberId.isEmpty) continue;
      seats.add(EventSeatRef(sessionId: sessionId, memberId: memberId));
    }
    return seats;
  }

  String _fileFor(EventSeatRef seat) => _context.join(
    journalRoot,
    _pathSegment(seat.sessionId),
    '${_pathSegment(seat.memberId)}.jsonl',
  );

  Future<T> _serialized<T>(EventSeatRef seat, Future<T> Function() action) {
    final key = _fileFor(seat);
    final previous = _seatTails[key] ?? Future<void>.value();
    final result = previous.then((_) => action());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _seatTails[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_seatTails[key], tail)) _seatTails.remove(key);
      }),
    );
    return result;
  }

  Future<({int sequence, int validBytes})> _lastSequence(String path) async {
    final stat = await _storage.stat(path);
    final size = stat.exists && stat.isFile ? stat.size : 0;
    if (size <= 0) {
      _cursors[path] = _SeatCursor();
      return (sequence: 0, validBytes: 0);
    }
    final cursor = _cursors[path];
    if (cursor != null && cursor.fileBytes == size) {
      return (sequence: cursor.lastSequence, validBytes: cursor.validBytes);
    }
    final tail = await _readLastSequence(path, size);
    _cursors[path] = _SeatCursor(
      lastSequence: tail.sequence,
      fileBytes: size,
      validBytes: tail.validBytes,
    );
    return tail;
  }

  void _noteAppend(String path, int sequence, int byteCount) {
    final cursor = _cursors.putIfAbsent(path, _SeatCursor.new);
    cursor.lastSequence = sequence;
    cursor.fileBytes += byteCount;
    cursor.validBytes = cursor.fileBytes;
    if (cursor.lineEndBytes.length == sequence - 1) {
      cursor.lineEndBytes.add(cursor.fileBytes);
    }
  }

  Future<({int sequence, int validBytes})> _readLastSequence(
    String path,
    int size,
  ) async {
    for (final window in _tailWindows) {
      final wholeFile = size <= window;
      final start = wholeFile ? 0 : size - window;
      final bytes = await _storage.readRange(path, start, size - start);
      if (bytes == null) continue;
      final validBytes = _completePrefixLength(bytes, wholeFile: wholeFile);
      if (validBytes == null) continue;
      final complete = bytes.sublist(0, validBytes);
      if (wholeFile) {
        // The window holds the whole file, so a bad tail record is real
        // corruption rather than a fragment cut by the window start.
        return (sequence: _lastSequenceIn(complete), validBytes: validBytes);
      }
      // The last record may start before this window; only a window-wide
      // fragment fails to decode, so widen the window and retry.
      final sequence = _sequenceAtTail(complete);
      if (sequence == null) continue;
      return (sequence: sequence, validBytes: start + validBytes);
    }
    final bytes = await _storage.readRange(path, 0, size);
    final complete = bytes ?? const <int>[];
    final validBytes = _completePrefixLength(complete, wholeFile: true) ?? 0;
    final sequence = _lastSequenceIn(complete.sublist(0, validBytes));
    return (sequence: sequence, validBytes: validBytes);
  }

  Stream<EventEnvelope> _readEvents(
    String path, {
    required EventSeatRef seat,
    required int start,
    required int size,
    required _SeatCursor cursor,
  }) async* {
    var offset = start;
    var recordEnd = start;
    final pending = BytesBuilder(copy: false);
    while (offset < size) {
      final take = math.min(_readChunkBytes, size - offset);
      final slice = await _storage.readRange(path, offset, take);
      if (slice == null || slice.isEmpty) break;
      offset += slice.length;
      pending.add(slice);
      final data = pending.takeBytes();
      var consumed = 0;
      for (var index = 0; index < data.length; index++) {
        if (data[index] != 0x0A) continue;
        final line = data.sublist(consumed, index);
        consumed = index + 1;
        recordEnd += line.length + 1;
        final event = _eventFromLine(line, seat);
        if (event == null) {
          throw const FormatException('Malformed event journal record');
        }
        if (cursor.lineEndBytes.length == event.sequence - 1) {
          cursor.lineEndBytes.add(recordEnd);
        }
        yield event;
      }
      if (consumed < data.length) pending.add(data.sublist(consumed));
    }
  }
}

final class _SeatCursor {
  _SeatCursor({this.lastSequence = 0, this.fileBytes = 0, this.validBytes = 0});

  int lastSequence;
  int fileBytes;
  int validBytes;
  final List<int> lineEndBytes = [];
}

int? _sequenceAtTail(List<int> bytes) {
  try {
    return _lastSequenceIn(bytes);
  } on FormatException {
    return null;
  }
}

int _lastSequenceIn(List<int> bytes) {
  if (bytes.isEmpty) return 0;
  var end = bytes.length;
  if (bytes[end - 1] == 0x0A) end--;
  if (end == 0) {
    throw const FormatException('Malformed event journal record');
  }
  var start = 0;
  for (var index = end - 1; index >= 0; index--) {
    if (bytes[index] != 0x0A) continue;
    start = index + 1;
    break;
  }
  final event = _eventFromLine(bytes.sublist(start, end), null);
  if (event == null) {
    throw const FormatException('Malformed event journal record');
  }
  return event.sequence;
}

EventEnvelope? _eventFromLine(List<int> line, EventSeatRef? seat) {
  if (line.isEmpty) return null;
  try {
    final decoded = jsonDecode(utf8.decode(line));
    final event = const AgentEventCodec().decodeEnvelope(decoded);
    if (seat != null && event.seat != seat) return null;
    return event;
  } on FormatException {
    return null;
  }
}

int? _completePrefixLength(List<int> bytes, {required bool wholeFile}) {
  if (bytes.isEmpty) return 0;
  if (bytes.last == 0x0A) return bytes.length;
  for (var index = bytes.length - 1; index >= 0; index--) {
    if (bytes[index] == 0x0A) return index + 1;
  }
  return wholeFile ? 0 : null;
}

String _pathSegment(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');

String? _fromPathSegment(String segment) {
  if (segment.isEmpty) return null;
  var padded = segment;
  switch (padded.length % 4) {
    case 1:
      return null;
    case 2:
      padded = '$padded==';
    case 3:
      padded = '$padded=';
  }
  try {
    return utf8.decode(base64Url.decode(padded));
  } on FormatException {
    return null;
  }
}
