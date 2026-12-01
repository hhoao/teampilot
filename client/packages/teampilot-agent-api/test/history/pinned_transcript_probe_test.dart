import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test(
    'probePinnedTranscript picks the fullest bucket and prefers pinned ties',
    () async {
      final fs = _FakeFs()
        ..dirs.addAll([
          '/root/projects',
          '/root/projects/a',
          '/root/projects/b',
        ])
        ..files['/root/projects/a/s1.jsonl'] = 10
        ..files['/root/projects/b/s1.jsonl'] = 40;

      final result = await probePinnedTranscript(
        fs: fs,
        toolRoots: const ['/root'],
        sessionId: 's1',
        bucket: 'a',
        layoutSegments: const ['projects'],
        matchDirectories: false,
      );
      expect(result.exists, isTrue);
      expect(result.matchedPath, '/root/projects/b/s1.jsonl');
    },
  );

  test('probePinnedTranscript reports absence for a missing id', () async {
    final fs = _FakeFs()..dirs.addAll(['/root/projects']);
    expect(
      await probePinnedTranscript(
        fs: fs,
        toolRoots: const ['/root'],
        sessionId: 'nope',
        bucket: 'a',
        layoutSegments: const ['projects'],
      ),
      isA<PinnedTranscriptProbeResult>().having(
        (r) => r.exists,
        'exists',
        false,
      ),
    );
  });
}

final class _FakeFs implements AgentFileSystem {
  final Set<String> dirs = {};
  final Map<String, int> files = {};

  @override
  PathAddressing get addressing => PathAddressing.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: dirs.contains(path) || files.containsKey(path),
    isDirectory: dirs.contains(path),
    isFile: files.containsKey(path),
    size: files[path],
  );

  @override
  Future<List<AgentDirEntry>> listDir(String path) async => [
    for (final d in dirs)
      if (p.posix.dirname(d) == path)
        _Entry(name: p.posix.basename(d), isDirectory: true),
    for (final f in files.keys)
      if (p.posix.dirname(f) == path)
        _Entry(name: p.posix.basename(f), isDirectory: false),
  ];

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
    this.isDirectory = false,
    this.isFile = false,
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
  DateTime? get mtime => null;
}

final class _Entry implements AgentDirEntry {
  const _Entry({required this.name, required this.isDirectory});
  @override
  final String name;
  @override
  final bool isDirectory;
}
