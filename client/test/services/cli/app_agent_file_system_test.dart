import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_file_system.dart';
import 'package:teampilot/services/io/filesystem.dart';

void main() {
  test('AppAgentFileSystem projects stat into AgentFileStat', () async {
    final adapter = AppAgentFileSystem(_FakeFilesystem()
      ..statResult = const FsStat(
        kind: FsEntityKind.file,
        mtime: null,
      ));
    final stat = await adapter.stat('/x/y.json');
    expect(stat.exists, isTrue);
    expect(stat.mtime, isNull);
  });

  test('AppAgentFileSystem forwards joinAll and readString', () async {
    final fs = _FakeFilesystem()..text = 'hello';
    final adapter = AppAgentFileSystem(fs);
    expect(adapter.joinAll(['/cfg', 'teams', 't']), '/cfg/teams/t');
    expect(await adapter.readString('/x'), 'hello');
  });
}

/// Minimal `Filesystem` stand-in; only the three methods the adapter uses.
/// `pathContext` must be a real `p.Context` (the interface's static type) —
/// a `dynamic` getter is NOT a valid override.
final class _FakeFilesystem implements Filesystem {
  FsStat statResult = const FsStat(kind: FsEntityKind.notFound);
  String? text;

  @override
  p.Context get pathContext => p.posix;

  @override
  Future<FsStat> stat(String path) async => statResult;

  @override
  Future<String?> readString(String path) async => text;

  // Remaining Filesystem members are unused by the adapter; implemented as
  // no-ops/unsupported to satisfy the interface.
  @override
  bool get isRemote => false;
  @override
  Future<void> ensureDir(String path) async {}
  @override
  Future<void> removeRecursive(String path) async {}
  @override
  Future<void> rename(String from, String to) async {}
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<void> writeString(String path, String content) async {}
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {}
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      null;
  @override
  Future<void> appendBytes(String path, List<int> bytes) async {}
  @override
  Future<void> atomicWrite(String path, String content) async {}
  @override
  Future<List<FsDirEntry>> listDir(String path) async => const [];
  @override
  Future<bool> createSymlink({required String target, required String linkPath}) async =>
      false;
  @override
  Future<String?> readSymlinkTarget(String linkPath) async => null;
  @override
  Future<String?> resolveSymlink(String path) async => null;
  @override
  Future<void> copyTree({required String source, required String destination}) async {}
  @override
  Future<void> copyFile(String source, String destination) async {}
  @override
  Future<List<FsDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<String> createTempDir({String? prefix, String? parent}) async => '/tmp';
  @override
  Future<void> appendString(String path, String content) async {}
}
