import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/app_session.dart';
import 'package:teampilot/services/chat/conversation/history/acp_seat_transcript_reader.dart';
import 'package:teampilot/services/io/filesystem.dart';

import '../../../../support/in_memory_filesystem.dart';

class _StatFailsFilesystem extends InMemoryFilesystem {
  @override
  Future<FsStat> stat(String path) async => throw StateError('stat down');
}

/// Counts the two operations a poll tick must choose between: `stat` (cheap)
/// and a full `readString` (the multi-MB read the fingerprint exists to skip).
class _CountingFilesystem extends InMemoryFilesystem {
  int stats = 0;
  int reads = 0;

  @override
  Future<FsStat> stat(String path) {
    stats++;
    return super.stat(path);
  }

  @override
  Future<String?> readString(String path) {
    reads++;
    return super.readString(path);
  }
}

String _jsonl({String text = 'hello'}) => [
  jsonEncode({'v': 2, 'type': 'assistant', 'id': 'acp-a-1'}),
  jsonEncode({
    'v': 2,
    'type': 'part',
    'mid': 'acp-a-1',
    'i': 0,
    'part': {'kind': 'text', 'text': text},
  }),
].join('\n');

void main() {
  late InMemoryFilesystem fs;
  late AppSession session;
  late AcpSeatTranscriptReader reader;
  late String path;

  setUp(() {
    fs = InMemoryFilesystem();
    session = AppSession(
      sessionId: 'sess-a',
      workspaceId: 'ws-1',
      createdAt: 1,
    );
    reader = AcpSeatTranscriptReader(storage: fakeHomeStorage(filesystem: fs));
    path = reader.pathFor(session: session, memberId: 'm1', personal: true);
  });

  test('fingerprint is null when the transcript does not exist', () async {
    expect(
      await reader.fingerprint(session: session, memberId: 'm1', personal: true),
      isNull,
    );
  });

  test('load returns the decoded messages plus the file fingerprint', () async {
    await fs.writeString(path, _jsonl());

    final snapshot = await reader.load(
      session: session,
      memberId: 'm1',
      personal: true,
    );

    expect(snapshot.messages, hasLength(1));
    expect(snapshot.fingerprint, isNotNull);
    expect(snapshot.fingerprint!.size, greaterThan(0));
  });

  test('fingerprint changes when the transcript grows', () async {
    await fs.writeString(path, _jsonl());
    final before = await reader.fingerprint(
      session: session,
      memberId: 'm1',
      personal: true,
    );

    await fs.appendString(path, '\n${_jsonl(text: 'more')}');

    final after = await reader.fingerprint(
      session: session,
      memberId: 'm1',
      personal: true,
    );
    expect(before, isNotNull);
    expect(after, isNot(before));
  });

  test('an unchanged file keeps the same fingerprint', () async {
    await fs.writeString(path, _jsonl());
    final first = await reader.fingerprint(
      session: session,
      memberId: 'm1',
      personal: true,
    );
    final second = await reader.fingerprint(
      session: session,
      memberId: 'm1',
      personal: true,
    );
    expect(first, isNotNull);
    expect(second, first);
  });

  test('an unchanged poll costs one stat and zero reads', () async {
    final counting = _CountingFilesystem();
    await counting.writeString(path, _jsonl());
    final reader = AcpSeatTranscriptReader(
      storage: fakeHomeStorage(filesystem: counting),
    );
    final snapshot = await reader.load(
      session: session,
      memberId: 'm1',
      personal: true,
    );
    final statsAfterLoad = counting.stats;
    final readsAfterLoad = counting.reads;
    expect(snapshot.fingerprint, isNotNull);

    final probe = await reader.fingerprint(
      session: session,
      memberId: 'm1',
      personal: true,
    );

    expect(probe, snapshot.fingerprint);
    expect(counting.stats, statsAfterLoad + 1);
    // The whole point: a matching fingerprint never re-reads the bytes.
    expect(counting.reads, readsAfterLoad);
  });

  test('load still decodes when stat fails', () async {
    final statFails = _StatFailsFilesystem();
    await statFails.writeString(path, _jsonl());
    final reader = AcpSeatTranscriptReader(
      storage: fakeHomeStorage(filesystem: statFails),
    );

    final snapshot = await reader.load(
      session: session,
      memberId: 'm1',
      personal: true,
    );

    expect(snapshot.messages, hasLength(1));
    expect(snapshot.fingerprint, isNull);
  });
}
