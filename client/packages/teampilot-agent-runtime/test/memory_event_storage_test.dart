import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test(
    'stores byte ranges, append data, and immediate directory entries',
    () async {
      final storage = MemoryEventStorage(pathContext: p.posix);

      expect(
        await storage.stat('/journal'),
        const EventStorageStat(
          exists: false,
          isFile: false,
          isDirectory: false,
        ),
      );
      expect(await storage.readRange('/journal/a.jsonl', 0, 4), isNull);
      await storage.appendBytes('/journal/session/a.jsonl', [0, 1, 2]);
      await storage.appendBytes('/journal/session/a.jsonl', [3, 4]);
      await storage.appendBytes('/journal/session/b.jsonl', [9]);
      await storage.ensureDirectory('/journal/empty');

      expect(await storage.readRange('/journal/session/a.jsonl', 1, 2), [1, 2]);
      expect(await storage.readRange('/journal/session/a.jsonl', 4, 10), [4]);
      expect(
        await storage.readRange('/journal/session/a.jsonl', 5, 1),
        isEmpty,
      );
      final file = await storage.stat('/journal/session/a.jsonl');
      expect(
        (file.exists, file.isFile, file.isDirectory, file.size),
        (true, true, false, 5),
      );
      expect((await storage.stat('/journal/session')).isDirectory, isTrue);
      expect(
        (await storage.list('/journal/session')).map((entry) => entry.path),
        ['/journal/session/a.jsonl', '/journal/session/b.jsonl'],
      );
      expect(await storage.list('/missing'), isEmpty);
    },
  );

  test('rejects negative ranges and file-as-directory mutations', () async {
    final storage = MemoryEventStorage(pathContext: p.posix);
    await storage.appendBytes('/file', [1]);

    await expectLater(storage.readRange('/file', -1, 1), throwsRangeError);
    await expectLater(storage.readRange('/file', 0, -1), throwsRangeError);
    await expectLater(storage.ensureDirectory('/file'), throwsStateError);
    await expectLater(
      storage.appendBytes('/file/child', [2]),
      throwsStateError,
    );
  });

  test('truncates within bounds without extending files', () async {
    final storage = MemoryEventStorage(pathContext: p.posix);
    await storage.appendBytes('/file', [1, 2, 3, 4]);

    await storage.truncate('/file', 2);
    expect(await storage.readRange('/file', 0, 4), [1, 2]);
    expect((await storage.stat('/file')).size, 2);
    await storage.truncate('/file', 2);
    await storage.truncate('/missing', 2);
    expect((await storage.stat('/file')).size, 2);
    await storage.ensureDirectory('/directory');
    await expectLater(storage.truncate('/directory', 0), throwsStateError);
    await expectLater(storage.truncate('/file', 3), throwsRangeError);
    await expectLater(storage.truncate('/file', -1), throwsRangeError);
  });

  test('returned byte ranges do not alias stored data', () async {
    final storage = MemoryEventStorage(pathContext: p.posix);
    await storage.appendBytes('/file', [1, 2, 3]);
    final bytes = await storage.readRange('/file', 0, 3) as Uint8List;
    bytes[0] = 99;

    expect(await storage.readRange('/file', 0, 3), [1, 2, 3]);
  });
}
