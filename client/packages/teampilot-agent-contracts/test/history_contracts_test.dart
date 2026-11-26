import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:test/test.dart';

void main() {
  const context = HistoryContext(
    sessionId: 'session',
    memberId: 'member',
    agentId: AgentId('fake'),
    nativeSession: NativeSessionHandle('native-session'),
    rootIdentity: 'runtime-a|local|revision-3|fs-a|/root',
  );
  const source = TranscriptSource(
    id: 'transcript',
    kind: TranscriptSourceKind.jsonl,
    path: '/root/session.jsonl',
    nativeSession: NativeSessionHandle('located-native-session'),
  );
  const tool = ToolCallSnapshot(
    id: 'tool-1',
    name: 'shell',
    status: ToolCallStatus.completed,
    inputText: 'dart test',
    outputText: 'ok',
  );
  final entry = HistoryEntry(
    id: 'fake-1',
    role: HistoryEntryRole.assistant,
    parts: const [
      HistoryTextPart('Running tests'),
      HistoryToolPart(tool: tool, result: 'exit 0'),
    ],
    occurredAt: DateTime.utc(2026, 11, 26, 11),
    nativeEntryId: 'native-entry-1',
  );

  test('history roles, typed parts and entries have stable value equality', () {
    expect(HistoryEntryRole.values, [
      HistoryEntryRole.system,
      HistoryEntryRole.user,
      HistoryEntryRole.assistant,
      HistoryEntryRole.tool,
    ]);
    expect(const HistoryTextPart('text'), const HistoryTextPart('text'));
    expect(const HistoryTextPart('text'), isNot(const HistoryTextPart('')));
    expect(
      const HistoryToolPart(tool: tool),
      const HistoryToolPart(tool: tool),
    );
    expect(entry.parts.first, isA<HistoryTextPart>());
    expect(entry.parts.last, isA<HistoryToolPart>());
    expect(entry, _entry(entry));
    expect(entry.hashCode, _entry(entry).hashCode);
    expect(entry.copyWith(id: 'other'), isNot(entry));
  });

  test('history context includes complete root and native identity', () {
    expect(context.sessionId, 'session');
    expect(context.memberId, 'member');
    expect(context.nativeSession, const NativeSessionHandle('native-session'));
    expect(context, _context());
    expect(
      context.copyWith(rootIdentity: 'runtime-b|local|3|fs-a|/root'),
      isNot(context),
    );
    const noMember = HistoryContext(
      sessionId: 'session',
      agentId: AgentId('fake'),
      rootIdentity: 'runtime-a|local|3|fs-a|/root',
    );
    expect(noMember.memberId, isNull);
    expect(noMember.nativeSession, isNull);
    expect(
      () => HistoryContext(
        sessionId: '',
        agentId: AgentId('fake'),
        rootIdentity: 'root',
      ),
      throwsA(isA<AssertionError>()),
    );
  });

  test('transcript source, snapshot, cursor and page are immutable values', () {
    final entries = <HistoryEntry>[entry];
    final snapshot = HistorySnapshot(
      id: 'snapshot-1',
      context: context,
      source: source,
      revision: 'revision-1',
      entries: entries,
    );
    entries.clear();
    expect(snapshot.entries, [entry]);
    expect(() => snapshot.entries.clear(), throwsUnsupportedError);
    expect(snapshot, _snapshot(entry));
    expect(source, _source());
    expect(
      source.nativeSession,
      const NativeSessionHandle('located-native-session'),
    );

    final pageEntries = <HistoryEntry>[entry];
    final cursor = HistoryCursor(
      context: context,
      snapshotId: snapshot.id,
      source: source,
      revision: snapshot.revision,
      offset: 128,
      anchor: 'line-hash',
      limit: 25,
    );
    final page = HistoryPage(
      snapshotId: snapshot.id,
      hasMore: true,
      entries: pageEntries,
      nextCursor: cursor,
    );
    pageEntries.clear();
    expect(page.entries, [entry]);
    expect(() => page.entries.clear(), throwsUnsupportedError);
    expect(page.hasMore, isTrue);
    expect(page.nextCursor, cursor);
    expect(cursor, _cursor(snapshot));
    expect(cursor.limit, 25);
    final emptyPage = HistoryPage(
      snapshotId: 'empty',
      hasMore: false,
      entries: const [],
    );
    expect(emptyPage.entries, isEmpty);
    expect(emptyPage.nextCursor, isNull);
    expect(
      () => HistoryCursor(
        context: context,
        snapshotId: snapshot.id,
        source: source,
        revision: snapshot.revision,
        offset: -1,
      ),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => HistoryCursor(
        context: context,
        snapshotId: snapshot.id,
        source: source,
        revision: snapshot.revision,
        offset: 0,
        limit: 0,
      ),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => HistoryPage(
        snapshotId: snapshot.id,
        hasMore: true,
        entries: const [],
      ),
      throwsA(isA<AssertionError>()),
    );
  });

  test('incremental results and worker bytes are defensive copies', () {
    final entries = <HistoryEntry>[entry];
    final incremental = HistoryIncrementalResult(
      revision: 'revision-2',
      entries: entries,
      consumedBytes: 256,
    );
    entries.clear();
    expect(incremental.entries, [entry]);
    expect(() => incremental.entries.clear(), throwsUnsupportedError);
    expect(
      incremental,
      HistoryIncrementalResult(
        revision: 'revision-2',
        entries: [entry],
        consumedBytes: 256,
      ),
    );
    expect(
      () => HistoryIncrementalResult(
        revision: '',
        entries: const [],
        consumedBytes: 0,
      ),
      throwsArgumentError,
    );
    expect(HistoryReadMode.values, [
      HistoryReadMode.full,
      HistoryReadMode.page,
      HistoryReadMode.incremental,
    ]);

    final bytes = <int>[1, 2, 3];
    final request = HistoryWorkerRequest(
      spec: HistoryWorkerSpec(
        context: context,
        source: source,
        mode: HistoryReadMode.full,
      ),
      bytes: bytes,
    );
    bytes[0] = 9;
    expect(request.bytes, [1, 2, 3]);
    expect(() => request.bytes.clear(), throwsUnsupportedError);
    expect(() => request.bytes[0] = 9, throwsUnsupportedError);
  });

  test(
    'worker specs and result union encode full, page and incremental work',
    () {
      final snapshot = _snapshot(entry);
      final full = HistoryWorkerSpec(
        context: context,
        source: source,
        mode: HistoryReadMode.full,
      );
      final incremental = HistoryWorkerSpec(
        context: context,
        source: source,
        mode: HistoryReadMode.incremental,
        previous: snapshot,
      );
      final page = HistoryWorkerSpec(
        context: context,
        source: source,
        mode: HistoryReadMode.page,
        cursor: _cursor(snapshot),
        limit: 50,
      );
      expect(full.mode, HistoryReadMode.full);
      expect(incremental.previous, snapshot);
      expect(page.limit, 50);
      expect(
        () => HistoryWorkerSpec(
          context: context,
          source: source,
          mode: HistoryReadMode.page,
          limit: 50,
        ),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => HistoryWorkerSpec(
          context: context,
          source: source,
          mode: HistoryReadMode.incremental,
        ),
        throwsA(isA<AssertionError>()),
      );

      final snapshotResult = HistorySnapshotResult(snapshot);
      final pageResult = HistoryPageResult(
        HistoryPage(snapshotId: snapshot.id, hasMore: false, entries: [entry]),
      );
      final entriesResult = HistoryEntriesResult(
        HistoryIncrementalResult(
          revision: 'revision-2',
          entries: [entry],
          consumedBytes: 128,
        ),
      );
      expect(snapshotResult, HistorySnapshotResult(_snapshot(entry)));
      expect(pageResult, isA<HistoryPageResult>());
      expect(entriesResult, isA<HistoryEntriesResult>());
      expect(snapshotResult, isNot(pageResult));
    },
  );

  test(
    'history reader and split capability ports retain their narrow shapes',
    () {
      final reader = _Reader();
      final Future<HistorySnapshot?> Function(HistoryContext) locate =
          reader.locate;
      final Future<HistorySnapshot?> Function(HistorySnapshot) refresh =
          reader.refresh;
      final Future<HistoryPage?> Function(HistoryCursor) readPage =
          reader.readPage;
      final Stream<HistorySnapshot> Function() snapshots = reader.snapshots;
      final Future<NativeSessionHandle?> Function(HistoryContext) resumeHandle =
          reader.resumeHandle;
      final Future<void> Function() close = reader.close;
      expect(locate, isA<Function>());
      expect(refresh, isA<Function>());
      expect(readPage, isA<Function>());
      expect(snapshots, isA<Function>());
      expect(resumeHandle, isA<Function>());
      expect(close, isA<Function>());

      expect(_Locator(), isA<TranscriptLocator>());
      expect(_Decoder(), isA<TranscriptDecoder>());
      expect(_IncrementalStrategy(), isA<IncrementalHistoryStrategy>());
      expect(_Worker(), isA<HistoryWorker>());
      expect(_WorkerFactory(), isA<HistoryWorkerFactory>());
      expect(_ToolSemantics(), isA<ToolCallSemantics>());
      expect(_ResumeStrategy(), isA<SessionResumeStrategy>());
    },
  );

  test(
    'tool semantics are typed and independent of agent identity switches',
    () {
      expect(ToolCallCategory.values, [
        ToolCallCategory.read,
        ToolCallCategory.edit,
        ToolCallCategory.write,
        ToolCallCategory.execute,
        ToolCallCategory.search,
        ToolCallCategory.other,
      ]);
      expect(TranscriptSourceKind.values, [
        TranscriptSourceKind.jsonl,
        TranscriptSourceKind.sqlite,
        TranscriptSourceKind.other,
      ]);
      expect(_ToolSemantics(), isA<AgentCapability>());
      expect(_WorkerFactory(), isA<AgentCapability>());
    },
  );
}

HistoryEntry _entry(HistoryEntry value) => HistoryEntry(
  id: value.id,
  role: value.role,
  parts: value.parts,
  occurredAt: value.occurredAt,
  nativeEntryId: value.nativeEntryId,
);

HistoryContext _context() => const HistoryContext(
  sessionId: 'session',
  memberId: 'member',
  agentId: AgentId('fake'),
  nativeSession: NativeSessionHandle('native-session'),
  rootIdentity: 'runtime-a|local|revision-3|fs-a|/root',
);

TranscriptSource _source() => const TranscriptSource(
  id: 'transcript',
  kind: TranscriptSourceKind.jsonl,
  path: '/root/session.jsonl',
  nativeSession: NativeSessionHandle('located-native-session'),
);

HistorySnapshot _snapshot(HistoryEntry entry) => HistorySnapshot(
  id: 'snapshot-1',
  context: _context(),
  source: _source(),
  revision: 'revision-1',
  entries: [entry],
);

HistoryCursor _cursor(HistorySnapshot snapshot) => HistoryCursor(
  context: snapshot.context,
  snapshotId: snapshot.id,
  source: snapshot.source,
  revision: snapshot.revision,
  offset: 128,
  anchor: 'line-hash',
  limit: 25,
);

extension on HistoryEntry {
  HistoryEntry copyWith({required String id}) => HistoryEntry(
    id: id,
    role: role,
    parts: parts,
    occurredAt: occurredAt,
    nativeEntryId: nativeEntryId,
  );
}

extension on HistoryContext {
  HistoryContext copyWith({required String rootIdentity}) => HistoryContext(
    sessionId: sessionId,
    memberId: memberId,
    agentId: agentId,
    nativeSession: nativeSession,
    rootIdentity: rootIdentity,
  );
}

final class _Reader implements HistoryReader {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Locator implements TranscriptLocator {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Decoder implements TranscriptDecoder {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _IncrementalStrategy implements IncrementalHistoryStrategy {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Worker implements HistoryWorker {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _WorkerFactory implements HistoryWorkerFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _ToolSemantics implements ToolCallSemantics {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _ResumeStrategy implements SessionResumeStrategy {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
