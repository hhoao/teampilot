import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('fs is the port, so a host Filesystem sub-type is accepted unchanged',
      () {
    final context = SessionHistoryContext(
      fs: _FakeFs(),
      taskId: 't1',
      env: const {'A': '1'},
      transcriptRoots: const ['/root'],
      bucket: 'b',
    );
    final AgentFileSystem port = context.fs;
    expect(port.pathContext.separator, '/');
  });

  test('optional fields default to null and the cache-token typedef binds', () {
    const context = SessionHistoryContext(
      fs: _NoopFs(),
      taskId: 't1',
      env: {},
      transcriptRoots: [],
      bucket: 'b',
    );
    expect(context.persistedNativeId, isNull);
    expect(context.manifestDataRoot, isNull);
    final SessionHistoryCacheTokenResolver resolver = (ctx) async => ctx.taskId;
    expect(resolver(context), completion('t1'));
  });
}

final class _FakeFs implements AgentFileSystem {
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
