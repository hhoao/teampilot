import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('aiHistoryPathCacheToken encodes path|mtime|byteLength', () async {
    final fs = _FakeFs();
    final token = await aiHistoryPathCacheToken(
      fs: fs,
      path: '/root/s1.jsonl',
      byteLength: 42,
    );
    expect(token, '/root/s1.jsonl|2026-01-02T03:04:00.000Z|42');
  });

  test(
    'aiHistoryPathLiveCacheToken returns null when size is unknown',
    () async {
      final fs = _FakeFs()..size = null;
      expect(
        await aiHistoryPathLiveCacheToken(fs: fs, path: '/root/s1.jsonl'),
        isNull,
      );
    },
  );

  test(
    'aiHistoryTxtDirCacheFingerprint is the sentinel for a missing dir',
    () async {
      final fs = _FakeFs()..dirExists = false;
      expect(
        await aiHistoryTxtDirCacheFingerprint(fs: fs, dir: '/root/terminals'),
        'terminals:empty',
      );
    },
  );
}

final class _FakeFs implements AgentFileSystem {
  bool dirExists = true;
  int? size = 42;

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: dirExists,
    isDirectory: dirExists,
    isFile: !dirExists,
    size: size,
  );

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];

  @override
  Future<String?> readString(String path) async => null;

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;

  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];

  @override
  Future<void> ensureDir(String path) async {}

  @override
  Future<void> atomicWrite(String path, String content) async {}

  @override
  Future<void> removeRecursive(String path) async {}
}

final class _Stat implements AgentFileStat {
  const _Stat({
    required this.exists,
    required this.isDirectory,
    required this.isFile,
    this.size,
  });
  @override
  final bool exists;
  @override
  final bool isDirectory;
  @override
  final bool isFile;
  @override
  final int? size;
  @override
  DateTime? get mtime => DateTime.utc(2026, 1, 2, 3, 4);
}
