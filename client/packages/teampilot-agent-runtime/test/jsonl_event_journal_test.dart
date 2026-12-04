import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

/// The journal root below is POSIX, so both the expectations and the storage
/// must be spelled POSIX even when the test host is Windows.
final _posix = p.Context(style: p.Style.posix);

void main() {
  test(
    'concurrent appends are serialized into continuous seat sequences',
    () async {
      final storage = MemoryEventStorage(pathContext: _posix);
      final journal = _journal(storage);
      const seat = EventSeatRef(sessionId: 'session', memberId: 'member');

      final events = await Future.wait([
        for (var index = 0; index < 40; index++)
          journal.append(_draft(seat, 'event-$index')),
      ]);

      expect(events.map((event) => event.sequence), [
        for (var sequence = 1; sequence <= 40; sequence++) sequence,
      ]);
      final replayed = await journal.replay(seat).toList();
      expect(replayed, events);
      expect(replayed.map((event) => event.eventId), [
        for (var index = 0; index < 40; index++) 'event-$index',
      ]);
    },
  );

  test(
    'different seats have independent sequences and encoded paths',
    () async {
      final storage = MemoryEventStorage(pathContext: _posix);
      final journal = _journal(storage);
      const a = EventSeatRef(sessionId: '会话/一', memberId: '成员=甲');
      const b = EventSeatRef(sessionId: '会话/一', memberId: 'member-b');

      final firstA = await journal.append(_draft(a, 'a1'));
      final firstB = await journal.append(_draft(b, 'b1'));
      final secondA = await journal.append(_draft(a, 'a2'));

      expect([firstA.sequence, firstB.sequence, secondA.sequence], [1, 1, 2]);
      expect((await journal.replay(a).toList()).map((event) => event.payload), [
        const TextDelta('a1'),
        const TextDelta('a2'),
      ]);
      expect(
        await journal.seatsForSession(a.sessionId),
        unorderedEquals([a, b]),
      );
      final sessionPath = _posix.join(
        '/runtime/events',
        _segment(a.sessionId),
      );
      final names = (await storage.list(
        sessionPath,
      )).map((entry) => _posix.basename(entry.path));
      expect(names, contains('${_segment(a.memberId)}.jsonl'));
      expect(
        names.every((name) => !name.contains('=') && !name.contains('/')),
        isTrue,
      );
    },
  );

  test(
    'cold journal replays durable envelopes and continues the sequence',
    () async {
      final storage = MemoryEventStorage(pathContext: _posix);
      const seat = EventSeatRef(sessionId: 'cold', memberId: 'member');
      final occurredAt = DateTime.utc(2026, 11, 27, 1, 2, 3, 4);
      final first = await _journal(storage).append(
        EventDraft(
          seat: seat,
          agentId: const AgentId('codex'),
          source: EventSource.tui,
          sourceCursor: const EventCursor(source: EventSource.tui, value: '7'),
          occurredAt: occurredAt,
          nativeEventId: 'native-7',
          payload: const TextDelta('你好'),
        ),
      );

      final reopened = _journal(storage);
      expect(await reopened.replay(seat).toList(), [first]);
      final second = await reopened.append(_draft(seat, 'second'));

      expect(second.sequence, 2);
      expect((await reopened.replay(seat, afterSequence: 1).toList()), [
        second,
      ]);
      expect(first.occurredAt, occurredAt);
      expect(
        first.sourceCursor,
        const EventCursor(source: EventSource.tui, value: '7'),
      );
    },
  );

  test(
    'warm incremental replay skips prefix bytes using line-end offsets',
    () async {
      final storage = _CountingStorage(MemoryEventStorage(pathContext: _posix));
      final journal = _journal(storage);
      const seat = EventSeatRef(sessionId: 'warm', memberId: 'member');
      for (var index = 0; index < 15; index++) {
        await journal.append(_draft(seat, 'event-$index'));
      }
      storage.reset();

      final tail = await journal.replay(seat, afterSequence: 14).toList();

      expect(tail.single.payload, const TextDelta('event-14'));
      expect(storage.rangeBytesRead, lessThan(512));
    },
  );

  test(
    'reopened append finds the last sequence from a bounded tail window',
    () async {
      final storage = _CountingStorage(MemoryEventStorage(pathContext: _posix));
      const seat = EventSeatRef(sessionId: 'tail', memberId: 'member');
      final original = _journal(storage);
      for (var index = 0; index < 80; index++) {
        await original.append(_draft(seat, 'payload-$index-${'x' * 200}'));
      }
      final path = _fileFor(seat);
      final size = (await storage.stat(path)).size;
      storage.reset();

      final reopened = _journal(storage);
      final next = await reopened.append(_draft(seat, 'after-reopen'));

      expect(next.sequence, 81);
      expect(storage.rangeBytesRead, greaterThan(0));
      expect(storage.rangeBytesRead, lessThan(size));
      expect(storage.rangeBytesRead, lessThan(8 * 1024));
    },
  );

  test(
    'reopened append finds a last record longer than every tail window',
    () async {
      for (final payloadBytes in [20 * 1024, 100 * 1024]) {
        final storage = MemoryEventStorage(pathContext: _posix);
        const seat = EventSeatRef(sessionId: 'wide', memberId: 'member');
        final original = _journal(storage);
        final first = await original.append(_draft(seat, 'one'));
        final large = await original.append(_draft(seat, 'y' * payloadBytes));

        final reopened = _journal(storage);
        final next = await reopened.append(_draft(seat, 'after'));

        expect(large.sequence, 2);
        expect(next.sequence, 3);
        expect(
          (await reopened.replay(seat).toList()).map((event) => event.sequence),
          [first.sequence, large.sequence, next.sequence],
        );
      }
    },
  );

  test(
    'Unicode records keep byte offsets across read chunks and warm appends',
    () async {
      final storage = _CountingStorage(MemoryEventStorage(pathContext: _posix));
      final journal = _journal(storage);
      const seat = EventSeatRef(sessionId: 'unicode', memberId: '成员');
      final large = List.filled(12000, '你好🌍').join();
      final first = await journal.append(_draft(seat, large));
      storage.reset();
      final second = await journal.append(_draft(seat, '第二行'));

      expect(second.sequence, 2);
      expect(storage.rangeBytesRead, 0);
      storage.reset();
      final replayed = await journal.replay(seat).toList();
      expect(replayed, [first, second]);
      expect((replayed.first.payload as TextDelta).text, large);
      expect(storage.rangeBytesRead, greaterThan(64 * 1024));
    },
  );

  test(
    'a partial trailing record is separated before the next append',
    () async {
      final storage = MemoryEventStorage(pathContext: _posix);
      const seat = EventSeatRef(sessionId: 'partial', memberId: 'member');
      final first = await _journal(storage).append(_draft(seat, 'one'));
      final path = _fileFor(seat);
      await storage.appendBytes(path, utf8.encode('{"schemaVersion":1'));

      final reopened = _journal(storage);
      final second = await reopened.append(_draft(seat, 'two'));

      expect(second.sequence, 2);
      expect((await reopened.replay(seat).toList()), [first, second]);
      final bytes = await storage.readRange(
        path,
        0,
        (await storage.stat(path)).size,
      );
      expect(utf8.decode(bytes!), isNot(contains('{"schemaVersion":1\n')));
      expect(utf8.decode(bytes), endsWith('\n'));
    },
  );

  test('complete malformed records fail replay and append closed', () async {
    final storage = MemoryEventStorage(pathContext: _posix);
    const seat = EventSeatRef(sessionId: 'corrupt', memberId: 'member');
    final first = await _journal(storage).append(_draft(seat, 'one'));
    final path = _fileFor(seat);
    await storage.appendBytes(path, utf8.encode('{"schemaVersion":1}\n'));
    final reopened = _journal(storage);

    await expectLater(reopened.replay(seat).toList(), throwsFormatException);
    await expectLater(
      reopened.append(_draft(seat, 'two')),
      throwsFormatException,
    );
    final bytes = await storage.readRange(
      path,
      0,
      (await storage.stat(path)).size,
    );
    expect(
      utf8.decode(bytes!),
      contains(jsonEncode(const AgentEventCodec().encodeEnvelope(first))),
    );
    expect(utf8.decode(bytes), endsWith('{"schemaVersion":1}\n'));
  });

  test('unknown event schema fails replay and append closed', () async {
    final storage = MemoryEventStorage(pathContext: _posix);
    const seat = EventSeatRef(sessionId: 'unknown', memberId: 'member');
    await storage.ensureDirectory(_posix.dirname(_fileFor(seat)));
    await storage.appendBytes(
      _fileFor(seat),
      utf8.encode('{"schemaVersion":999,"type":"future"}\n'),
    );
    final reopened = _journal(storage);

    await expectLater(reopened.replay(seat).toList(), throwsFormatException);
    await expectLater(
      reopened.append(_draft(seat, 'two')),
      throwsFormatException,
    );
  });

  test('blank complete records fail replay and append closed', () async {
    final storage = MemoryEventStorage(pathContext: _posix);
    const seat = EventSeatRef(sessionId: 'blank', memberId: 'member');
    await storage.ensureDirectory(_posix.dirname(_fileFor(seat)));
    await storage.appendBytes(_fileFor(seat), utf8.encode('\n'));
    final reopened = _journal(storage);

    await expectLater(reopened.replay(seat).toList(), throwsFormatException);
    await expectLater(
      reopened.append(_draft(seat, 'two')),
      throwsFormatException,
    );
  });

  test(
    'failed append leaves partial-tail recovery state intact for retry',
    () async {
      final backing = MemoryEventStorage(pathContext: _posix);
      final storage = _FailingStorage(backing);
      const seat = EventSeatRef(sessionId: 'retry', memberId: 'member');
      final first = await _journal(storage).append(_draft(seat, 'one'));
      await backing.appendBytes(_fileFor(seat), utf8.encode('{"partial":'));
      storage.failNext = true;
      final journal = _journal(storage);

      await expectLater(
        journal.append(_draft(seat, 'failed')),
        throwsStateError,
      );
      final retried = await journal.append(_draft(seat, 'retried'));

      expect(retried.sequence, 2);
      expect((await journal.replay(seat).toList()), [first, retried]);
    },
  );

  test(
    'seat discovery lists metadata without reading journal bodies',
    () async {
      final storage = _CountingStorage(MemoryEventStorage(pathContext: _posix));
      final journal = _journal(storage);
      const seat = EventSeatRef(sessionId: 'listed', memberId: 'member');
      await journal.append(_draft(seat, 'one'));
      await storage.appendBytes(
        _posix.join('/runtime/events', _segment('listed'), 'empty.jsonl'),
        <int>[],
      );
      storage.reset();

      expect(await journal.seatsForSession('listed'), [seat]);
      expect(await journal.seatsForSession('missing'), isEmpty);
      expect(storage.rangeBytesRead, 0);
    },
  );

  test(
    'separate roots and storage instances do not share cursor state',
    () async {
      const seat = EventSeatRef(sessionId: 'same', memberId: 'member');
      final firstStorage = MemoryEventStorage(pathContext: _posix);
      final secondStorage = MemoryEventStorage(pathContext: _posix);
      final first = _journal(firstStorage, root: '/runtime/one');
      final second = _journal(secondStorage, root: '/runtime/two');

      final a = await first.append(_draft(seat, 'one'));
      final b = await second.append(_draft(seat, 'two'));

      expect([a.sequence, b.sequence], [1, 1]);
      expect((await first.replay(seat).toList()), [a]);
      expect((await second.replay(seat).toList()), [b]);
    },
  );
}

JsonlEventJournal _journal(
  EventStorage storage, {
  String root = '/runtime/events',
}) {
  var nextId = 0;
  return JsonlEventJournal(
    journalRoot: root,
    storage: storage,
    eventIdGenerator: () => 'event-${nextId++}',
    clock: () => DateTime.utc(2026, 11, 27),
  );
}

EventDraft _draft(EventSeatRef seat, String text) {
  final id = text.length > 80 ? 'large' : text;
  return EventDraft(
    seat: seat,
    agentId: const AgentId('codex'),
    source: EventSource.acp,
    occurredAt: DateTime.utc(2026, 11, 27),
    nativeEventId: 'native-$id',
    payload: TextDelta(text),
  );
}

String _segment(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');

String _fileFor(EventSeatRef seat) => _posix.join(
  '/runtime/events',
  _segment(seat.sessionId),
  '${_segment(seat.memberId)}.jsonl',
);

class _CountingStorage implements EventStorage {
  _CountingStorage(this.inner);

  final EventStorage inner;
  int rangeBytesRead = 0;

  void reset() => rangeBytesRead = 0;

  @override
  Future<void> appendBytes(String path, List<int> bytes) =>
      inner.appendBytes(path, bytes);

  @override
  Future<Uint8List?> readRange(String path, int start, int length) async {
    final bytes = await inner.readRange(path, start, length);
    rangeBytesRead += bytes?.length ?? 0;
    return bytes;
  }

  @override
  Future<void> truncate(String path, int length) =>
      inner.truncate(path, length);

  @override
  Future<EventStorageStat> stat(String path) => inner.stat(path);

  @override
  Future<void> ensureDirectory(String path) => inner.ensureDirectory(path);

  @override
  Future<List<EventStorageEntry>> list(String path) => inner.list(path);
}

class _FailingStorage implements EventStorage {
  _FailingStorage(this.inner);

  final EventStorage inner;
  bool failNext = false;

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    if (failNext) {
      failNext = false;
      throw StateError('append failed');
    }
    await inner.appendBytes(path, bytes);
  }

  @override
  Future<Uint8List?> readRange(String path, int start, int length) =>
      inner.readRange(path, start, length);

  @override
  Future<void> truncate(String path, int length) =>
      inner.truncate(path, length);

  @override
  Future<EventStorageStat> stat(String path) => inner.stat(path);

  @override
  Future<void> ensureDirectory(String path) => inner.ensureDirectory(path);

  @override
  Future<List<EventStorageEntry>> list(String path) => inner.list(path);
}
