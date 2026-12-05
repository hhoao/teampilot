import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart';
import 'package:teampilot_agent_kernel/teampilot_agent_kernel.dart';
import 'package:teampilot_agent_runtime/teampilot_agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  test(
    'full history is cached and pages match the complete snapshot',
    () async {
      final harness = _Harness();
      harness.fs.files[_source.path!] = _bytes(3);
      final published = <HistorySnapshot>[];
      final subscription = harness.reader.snapshots().listen(published.add);

      final first = await harness.reader.locate(_context);
      expect(first, isNotNull);
      expect(first!.entries.map((entry) => entry.id), [
        'entry-1',
        'entry-2',
        'entry-3',
      ]);
      final cached = await harness.reader.locate(_context);
      expect(cached, same(first));
      expect(harness.decoder.calls, 1);
      expect(
        await harness.reader.resumeHandle(_context),
        _source.nativeSession,
      );

      final newest = await harness.reader.readPage(
        HistoryCursor(
          context: _context,
          snapshotId: first.id,
          source: first.source,
          revision: first.revision,
          offset: 0,
          limit: 2,
        ),
      );
      expect(newest!.entries.map((entry) => entry.id), ['entry-3', 'entry-2']);
      expect(newest.hasMore, isTrue);
      expect(await harness.reader.readPage(newest.nextCursor!), isNotNull);
      final oldest = await harness.reader.readPage(newest.nextCursor!);
      expect(oldest!.entries.map((entry) => entry.id), ['entry-1']);
      expect(oldest.hasMore, isFalse);
      expect(
        [
          ...newest.entries,
          ...oldest.entries,
        ].reversed.map((entry) => entry.id),
        first.entries.map((entry) => entry.id),
      );
      expect(harness.decoder.calls, 1);
      await expectLater(
        harness.reader.readPage(
          HistoryCursor(
            context: _context,
            snapshotId: first.id,
            source: first.source,
            revision: first.revision,
            offset: 99,
          ),
        ),
        throwsStateError,
      );

      await Future<void>.delayed(Duration.zero);
      expect(published, [first]);
      await harness.reader.close();
      await subscription.cancel();
    },
  );

  test('page-first and full decoding produce equal records', () async {
    final harness = _Harness();
    final bytes = _bytes(3);
    harness.fs.files[_source.path!] = bytes;
    final cursor = HistoryCursor(
      context: _context,
      snapshotId: 'page-snapshot',
      source: _source,
      revision: sha256.convert(bytes).toString(),
      offset: 0,
      limit: 2,
    );

    final newest = await harness.reader.readPage(cursor);
    final older = await harness.reader.readPage(newest!.nextCursor!);
    final full = await harness.reader.locate(_context);

    expect(newest.entries.map((entry) => entry.id), ['entry-3', 'entry-2']);
    expect(older!.entries.map((entry) => entry.id), ['entry-1']);
    expect([...newest.entries, ...older.entries].reversed, full!.entries);
    expect(harness.decoder.calls, 3);
    await harness.reader.close();
  });

  test('uncached pages reject a cursor after the source changes', () async {
    final harness = _Harness();
    final original = _bytes(3);
    harness.fs.files[_source.path!] = original;
    final cursor = HistoryCursor(
      context: _context,
      snapshotId: 'stale-page',
      source: _source,
      revision: sha256.convert(original).toString(),
      offset: 0,
      limit: 2,
    );
    harness.fs.files[_source.path!] = _bytes(4);

    await expectLater(harness.reader.readPage(cursor), throwsStateError);
    expect(harness.decoder.calls, 0);
    await harness.reader.close();
  });

  test(
    'incremental refresh preserves record identity and emits snapshots',
    () async {
      final harness = _Harness();
      harness.fs.files[_source.path!] = _bytes(2);
      final published = <HistorySnapshot>[];
      final subscription = harness.reader.snapshots().listen(published.add);
      final first = await harness.reader.locate(_context);

      harness.fs.files[_source.path!] = _bytes(3);
      final refreshed = await harness.reader.refresh(first!);
      expect(refreshed, isNotNull);
      expect(refreshed!.revision, sha256.convert(_bytes(3)).toString());
      expect(refreshed.entries.map((entry) => entry.id), [
        'entry-1',
        'entry-2',
        'entry-3',
      ]);
      expect(identical(refreshed.entries.first, first.entries.first), isTrue);
      expect(harness.incremental.calls, 1);
      expect(await harness.reader.refresh(refreshed), same(refreshed));
      expect(harness.incremental.calls, 1);

      await Future<void>.delayed(Duration.zero);
      expect(published, [first, refreshed]);
      await harness.reader.close();
      await subscription.cancel();
    },
  );

  test('incremental workers must return the current byte revision', () async {
    final harness = _Harness();
    harness.fs.files[_source.path!] = _bytes(1);
    final first = await harness.reader.locate(_context);
    harness.fs.files[_source.path!] = _bytes(2);
    harness.incremental.invalidRevision = true;

    await expectLater(harness.reader.refresh(first!), throwsStateError);
    await harness.reader.close();
  });

  test(
    'separate runtime and root identities never share history cache',
    () async {
      final a = _Harness();
      final b = _Harness();
      a.fs.files[_source.path!] = _bytes(1);
      b.fs.files[_source.path!] = _bytes(2);
      final contextA = _context.copyWith(
        rootIdentity: 'runtime-a|plane-a|revision-1|fs-a|/root-a',
      );
      final contextB = _context.copyWith(
        rootIdentity: 'runtime-b|plane-b|revision-2|fs-b|/root-b',
      );

      final snapshotA = await a.reader.locate(contextA);
      final snapshotB = await b.reader.locate(contextB);
      expect(snapshotA!.entries, hasLength(1));
      expect(snapshotB!.entries, hasLength(2));
      expect(snapshotA.context, contextA);
      expect(snapshotB.context, contextB);
      expect(await a.reader.locate(contextA), same(snapshotA));
      expect(await b.reader.locate(contextB), same(snapshotB));

      await a.reader.close();
      await b.reader.close();
    },
  );

  test(
    'missing optional locator is null and missing worker factory fails closed',
    () async {
      final locator = _Locator();
      final registry = AgentRegistry.fromDefinitions([
        _Definition(const AgentId('no-locator'), const []),
        _Definition(const AgentId('no-factory'), [locator]),
      ]);
      final fs = _Fs();
      fs.files[_source.path!] = _bytes(1);
      final reader = RuntimeHistoryReader(
        registry: registry,
        fileSystemResolver: (_) async => fs,
        snapshotIdGenerator: () => 'snapshot',
      );

      expect(
        await reader.locate(
          const HistoryContext(
            sessionId: 'session',
            agentId: AgentId('no-locator'),
            rootIdentity: 'root',
          ),
        ),
        isNull,
      );
      await expectLater(
        reader.locate(
          const HistoryContext(
            sessionId: 'session',
            agentId: AgentId('no-factory'),
            rootIdentity: 'root',
          ),
        ),
        throwsStateError,
      );
      await reader.close();
    },
  );

  test('worker crash is discarded and the same reader can retry', () async {
    final harness = _Harness();
    harness.fs.files[_source.path!] = _bytes(1);
    harness.decoder.failures = 1;

    await expectLater(harness.reader.locate(_context), throwsStateError);
    expect(harness.factory.workers.single.closeCalls, 1);
    final snapshot = await harness.reader.locate(_context);
    expect(snapshot!.entries, hasLength(1));
    expect(harness.factory.workers, hasLength(2));
    await harness.reader.close();
  });

  test(
    'close releases workers without waiting for a paused subscriber',
    () async {
      final harness = _Harness();
      harness.fs.files[_source.path!] = _bytes(1);
      await harness.reader.locate(_context);
      final subscription = harness.reader.snapshots().listen((_) {})..pause();

      await harness.reader.close().timeout(const Duration(seconds: 1));
      expect(harness.factory.workers.single.closeCalls, 1);
      subscription.resume();
      await subscription.cancel();
    },
  );

  test(
    'dispose closes snapshots and workers and rejects all requests',
    () async {
      final harness = _Harness();
      harness.fs.files[_source.path!] = _bytes(1);
      final snapshot = await harness.reader.locate(_context);
      final done = harness.reader.snapshots().drain();
      final closing = harness.reader.close();

      expect(harness.reader.close(), same(closing));
      await closing;
      await done;
      expect(harness.factory.workers.single.closeCalls, 1);
      await expectLater(harness.reader.locate(_context), throwsStateError);
      await expectLater(harness.reader.refresh(snapshot!), throwsStateError);
      await expectLater(
        harness.reader.readPage(
          HistoryCursor(
            context: _context,
            snapshotId: snapshot.id,
            source: snapshot.source,
            revision: snapshot.revision,
            offset: 0,
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        harness.reader.resumeHandle(_context),
        throwsStateError,
      );
    },
  );
}

final _context = HistoryContext(
  sessionId: 'session',
  memberId: 'member',
  agentId: const AgentId('fake'),
  nativeSession: const NativeSessionHandle('context-native'),
  rootIdentity: 'runtime-a|plane-a|revision-1|fs-a|/root-a',
);

const _source = TranscriptSource(
  id: 'transcript',
  kind: TranscriptSourceKind.jsonl,
  path: '/root/session.jsonl',
  nativeSession: NativeSessionHandle('source-native'),
);

Uint8List _bytes(int count) => Uint8List.fromList(
  utf8.encode(
    [
      for (var index = 1; index <= count; index++)
        jsonEncode({
          'id': 'entry-$index',
          'role': 'assistant',
          'text': 'text-$index',
        }),
    ].join('\n'),
  ),
);

final class _Harness {
  _Harness() {
    factory = _CountingFactory(
      TranscriptHistoryWorkerFactory(
        decoder: decoder,
        incrementalStrategy: incremental,
        snapshotIdGenerator: () => 'snapshot-${++_snapshotIds}',
      ),
    );
    registry = AgentRegistry.fromDefinitions([
      _Definition(const AgentId('fake'), [locator, factory, incremental]),
    ]);
    reader = RuntimeHistoryReader(
      registry: registry,
      fileSystemResolver: (_) async => fs,
      snapshotIdGenerator: () => 'snapshot-${++_snapshotIds}',
    );
  }

  final fs = _Fs();
  final decoder = _Decoder();
  final incremental = _Incremental();
  final locator = _Locator();
  late final _CountingFactory factory;
  late final AgentRegistry registry;
  late final RuntimeHistoryReader reader;
  int _snapshotIds = 0;
}

final class _Locator implements TranscriptLocator {
  @override
  Future<TranscriptSource?> locate({
    required HistoryContext context,
    required AgentFileSystem fs,
  }) async => _source;
}

final class _Decoder implements TranscriptDecoder {
  int calls = 0;
  int failures = 0;

  @override
  Future<List<HistoryEntry>> decode({
    required HistoryContext context,
    required TranscriptSource source,
    required Uint8List bytes,
  }) async {
    calls++;
    if (failures > 0) {
      failures--;
      throw StateError('decoder crashed');
    }
    final text = utf8.decode(bytes);
    if (text.isEmpty) return const [];
    return [
      for (final line in const LineSplitter().convert(text))
        if (line.isNotEmpty) _entry(jsonDecode(line) as Map<String, dynamic>),
    ];
  }
}

final class _Incremental implements IncrementalHistoryStrategy {
  int calls = 0;
  bool invalidRevision = false;

  @override
  Future<HistoryIncrementalResult?> refresh({
    required HistoryContext context,
    required TranscriptSource source,
    required HistorySnapshot previous,
    required Uint8List bytes,
  }) async {
    calls++;
    final decoded = await _Decoder().decode(
      context: context,
      source: source,
      bytes: bytes,
    );
    final previousById = {
      for (final entry in previous.entries) entry.id: entry,
    };
    return HistoryIncrementalResult(
      revision: invalidRevision ? 'stale' : sha256.convert(bytes).toString(),
      entries: [for (final entry in decoded) previousById[entry.id] ?? entry],
      consumedBytes: bytes.length,
    );
  }
}

HistoryEntry _entry(Map<String, dynamic> json) => HistoryEntry(
  id: json['id'] as String,
  role: HistoryEntryRole.assistant,
  parts: [HistoryTextPart(json['text'] as String)],
);

final class _CountingFactory implements HistoryWorkerFactory {
  _CountingFactory(this._inner);

  final HistoryWorkerFactory _inner;
  final workers = <_TrackingWorker>[];

  @override
  HistoryWorker create(HistoryWorkerSpec spec) {
    final worker = _TrackingWorker(_inner.create(spec));
    workers.add(worker);
    return worker;
  }
}

final class _TrackingWorker implements HistoryWorker {
  _TrackingWorker(this._inner);

  final HistoryWorker _inner;
  int cancelCalls = 0;
  int closeCalls = 0;

  @override
  Future<HistoryWorkerResult> run(HistoryWorkerRequest request) =>
      _inner.run(request);

  @override
  void cancel() {
    cancelCalls++;
    _inner.cancel();
  }

  @override
  Future<void> close() async {
    closeCalls++;
    await _inner.close();
  }
}

final class _Fs implements AgentFileSystem {
  final files = <String, Uint8List>{};

  @override
  PathAddressing get addressing => PathAddressing.posix;

  @override
  Future<AgentFileStat> stat(String path) async =>
      _Stat(files.containsKey(path));

  @override
  Future<List<int>?> readBytes(String path) async {
    final bytes = files[path];
    return bytes == null ? null : Uint8List.fromList(bytes);
  }

  @override
  Future<String?> readString(String path) async {
    final bytes = files[path];
    return bytes == null ? null : String.fromCharCodes(bytes);
  }

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async {
    final bytes = files[path];
    if (bytes == null) return null;
    if (offset >= bytes.length) return const <int>[];
    final end = offset + length;
    return bytes.sublist(offset, end > bytes.length ? bytes.length : end);
  }

  @override
  Future<List<AgentDirEntry>> listDir(String path) async =>
      throw UnsupportedError('History fakes list files only');

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async =>
      throw UnsupportedError('History fakes list files only');

  @override
  Future<void> ensureDir(String path) async =>
      throw UnsupportedError('History fakes are read-only');

  @override
  Future<void> atomicWrite(String path, String content) async =>
      throw UnsupportedError('History fakes are read-only');

  @override
  Future<void> removeRecursive(String path) async =>
      throw UnsupportedError('History fakes are read-only');
}

final class _Stat implements AgentFileStat {
  const _Stat(this.exists);

  @override
  int? get size => null;

  @override
  DateTime? get mtime => null;

  @override
  final bool exists;

  @override
  bool get isDirectory => false;

  @override
  bool get isFile => exists;
}

final class _Definition implements AgentDefinition {
  const _Definition(this.id, this.capabilities);

  @override
  final AgentId id;

  @override
  final List<AgentCapability> capabilities;

  @override
  AgentManifest get manifest => AgentManifest(
    engineId: 'fake-engine',
    flavorId: id.value,
    supportedAgentVersions: const {'1.0.0'},
    supportedProtocols: const {},
    supportedTransports: const {},
    compatibleLaunches: const {},
    requiredPorts: const {},
    capabilities: const [],
    metadata: const AgentMetadata(
      displayName: 'fake',
      icon: 'fake.svg',
      usageCategory: 'cli',
    ),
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
