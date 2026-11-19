import 'package:ai_message_core/ai_message_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('NullSubagentSideResolver always misses and fingerprints null', () async {
    const resolver = NullSubagentSideResolver();
    final ctx = _ctx();
    expect(
      await resolver.resolve(
        part: _part(),
        ctx: ctx,
        parentHandle: null,
        rootTranscriptPath: null,
      ),
      isNull,
    );
    expect(
      await resolver.fingerprint(ctx: ctx, rootTranscriptPath: null),
      isNull,
    );
  });

  test('NoOpToolResultEnricher returns its input and needs no filesystem',
      () async {
    const enricher = NoOpToolResultEnricher();
    expect(enricher.requiresFilesystem, isFalse);
    expect(
      await enricher.enrich(
        messages: const [],
        ctx: null,
        rootTranscriptPath: null,
        bundle: null,
      ),
      isEmpty,
    );
  });
}

SessionHistoryContext _ctx() => SessionHistoryContext(
      fs: const _NoopFs(),
      taskId: 't1',
      env: const {},
      transcriptRoots: const [],
      bucket: 'b',
    );

AiToolCallPart _part() => const AiToolCallPart(
      toolCallId: 'call-1',
      toolName: 'Task',
    );

final class _NoopFs implements AgentFileSystem {
  const _NoopFs();
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async => const _NoopStat();
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}

final class _NoopStat implements AgentFileStat {
  const _NoopStat();
  @override
  bool get exists => false;
  @override
  bool get isFile => false;
  @override
  bool get isSymlink => false;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  DateTime? get mtime => null;
}
