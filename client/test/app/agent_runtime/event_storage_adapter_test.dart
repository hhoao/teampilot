import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot/services/agent_runtime/event_storage_adapter.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';

import '../../support/in_memory_filesystem.dart';
import 'package:teampilot_common/agent_id.dart';

void main() {
  test(
    'adapts filesystem byte ranges, stats, directories, and listings',
    () async {
      final filesystem = InMemoryFilesystem(pathContext: p.posix);
      final storage = FileEventStorageAdapter(filesystem);

      expect(
        await storage.stat('/missing'),
        const EventStorageStat(
          exists: false,
          isFile: false,
          isDirectory: false,
        ),
      );
      expect(await storage.readRange('/missing', 0, 4), isNull);
      await storage.ensureDirectory('/journal/session');
      await storage.appendBytes('/journal/session/成员.jsonl', [0, 1, 2]);
      await storage.appendBytes('/journal/session/成员.jsonl', [3, 4]);

      final range = await storage.readRange('/journal/session/成员.jsonl', 2, 10);
      expect(range, [2, 3, 4]);
      expect(range, isA<Uint8List>());
      expect(
        await storage.readRange('/journal/session/成员.jsonl', 5, 2),
        isEmpty,
      );
      expect(
        await storage.stat('/journal/session/成员.jsonl'),
        const EventStorageStat(
          exists: true,
          isFile: true,
          isDirectory: false,
          size: 5,
        ),
      );
      expect((await storage.stat('/journal/session')).isDirectory, isTrue);
      final entries = await storage.list('/journal/session');
      expect(entries.single.path, '/journal/session/成员.jsonl');
      expect(entries.single.stat.size, 5);
    },
  );

  test(
    'rejects negative byte ranges before calling the host filesystem',
    () async {
      final storage = FileEventStorageAdapter(
        InMemoryFilesystem(pathContext: p.posix),
      );

      await expectLater(storage.readRange('/file', -1, 1), throwsRangeError);
      await expectLater(storage.readRange('/file', 0, -1), throwsRangeError);
    },
  );

  test('truncates only to an existing in-bounds file prefix', () async {
    final filesystem = InMemoryFilesystem(pathContext: p.posix);
    final storage = FileEventStorageAdapter(filesystem);
    await storage.ensureDirectory('/journal');
    await storage.appendBytes('/journal/events.jsonl', [0, 1, 2, 3]);

    await storage.truncate('/journal/events.jsonl', 2);
    expect(await storage.readRange('/journal/events.jsonl', 0, 4), [0, 1]);
    expect((await storage.stat('/journal/events.jsonl')).size, 2);
    await expectLater(
      storage.truncate('/journal/events.jsonl', 3),
      throwsRangeError,
    );
    await expectLater(
      storage.truncate('/journal/events.jsonl', -1),
      throwsRangeError,
    );
    await expectLater(storage.truncate('/journal', 0), throwsStateError);
    await storage.truncate('/journal/missing.jsonl', 0);
  });

  test(
    'composes with the runtime JSONL journal without production wiring',
    () async {
      final filesystem = InMemoryFilesystem(pathContext: p.posix);
      var nextId = 0;
      final journal = JsonlEventJournal(
        journalRoot: '/runtime/events',
        storage: FileEventStorageAdapter(filesystem),
        eventIdGenerator: () => 'event-${nextId++}',
        clock: () => DateTime.utc(2026, 11, 27),
      );
      const seat = EventSeatRef(sessionId: '会话', memberId: '成员');
      final draft = EventDraft(
        seat: seat,
        agentId: AgentId('codex'),
        source: EventSource.headless,
        occurredAt: DateTime.utc(2026, 11, 27),
        payload: const TextDelta('你好🌍'),
      );

      final appended = await journal.append(draft);
      final replayed = await journal.replay(seat).toList();

      expect(replayed, [appended]);
      expect(await journal.seatsForSession(seat.sessionId), [seat]);
    },
  );
}
