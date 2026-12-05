import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/io/filesystem.dart';
import 'package:teampilot_agent_api/ports.dart';

void main() {
  test('app Filesystem satisfies the api AgentFileSystem port', () {
    final AgentFileSystem port = _FakeFilesystem();
    expect(identical(port.pathContext, p.posix), isTrue);
  });

  test('FsStat satisfies AgentFileStat without copying', () {
    final mtime = DateTime.utc(2026);
    final AgentFileStat port = FsStat(
      kind: FsEntityKind.file,
      size: 7,
      mtime: mtime,
    );
    expect(port.exists, isTrue);
    expect(port.isFile, isTrue);
    expect(port.isDirectory, isFalse);
    expect(port.size, 7);
    expect(port.mtime, mtime);
  });

  test('FsDirEntry satisfies AgentDirEntry', () {
    const AgentDirEntry port = FsDirEntry(name: 'a.jsonl', isDirectory: false);
    expect(port.name, 'a.jsonl');
    expect(port.isDirectory, isFalse);
  });

  test('notFound stat reports exists=false', () {
    final AgentFileStat port = const FsStat(kind: FsEntityKind.notFound);
    expect(port.exists, isFalse);
  });
}

final class _FakeFilesystem with PathAddressingFromContext implements Filesystem {
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<FsStat> stat(String path) async =>
      const FsStat(kind: FsEntityKind.notFound);
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<FsDirEntry>> listDir(String path) async => const [];
  @override
  bool get isRemote => false;
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  Future<void> rename(String from, String to) async {}
  @override
  Future<void> writeString(String path, String content) async {}
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {}
  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;
  @override
  Future<void> appendBytes(String path, List<int> bytes) async {}
  @override
  Future<void> atomicWrite(String path, String content) async {}
  @override
  Future<bool> createSymlink({
    required String target,
    required String linkPath,
  }) async => false;
  @override
  Future<String?> readSymlinkTarget(String linkPath) async => null;
  @override
  Future<String?> resolveSymlink(String path) async => null;
  @override
  Future<void> copyTree({
    required String source,
    required String destination,
  }) async {}
  @override
  Future<void> copyFile(String source, String destination) async {}
  @override
  Future<List<FsDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<String> createTempDir({String? prefix, String? parent}) async =>
      '/tmp';
  @override
  Future<void> appendString(String path, String content) async {}
}
