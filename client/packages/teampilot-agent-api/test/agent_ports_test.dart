import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('AgentFileStat projects kind, size and mtime', () {
    final mtime = DateTime.utc(2026, 1, 2, 3, 4);
    final present = _FakeStat(
      exists: true,
      isFile: true,
      size: 12,
      mtime: mtime,
    );
    final missing = _FakeStat(exists: false);
    expect(present.exists, isTrue);
    expect(present.isFile, isTrue);
    expect(present.isDirectory, isFalse);
    expect(present.size, 12);
    expect(present.mtime, mtime);
    expect(missing.exists, isFalse);
  });

  test('AgentFileSystem declares the five host operations', () {
    final fs = _FakeFileSystem();
    expect(fs.pathContext.separator, '/');
    expect(fs.listDir('/x'), completion(isEmpty));
  });

  test('RosterActivityCapability is an AgentCapability', () {
    expect(_FakeRosterActivity(), isA<AgentCapability>());
  });

  test('AgentFileSystem exposes ranged reads and recursive listing', () async {
    final AgentFileSystem fs = _FakeFileSystem();
    expect(await fs.readBytesRange('/a', 0, 4), [1, 2, 3, 4]);
    expect(await fs.listDirRecursive('/a'), isEmpty);
  });

  test('AgentFileSystem exposes the write operations mcp needs', () async {
    final AgentFileSystem fs = _FakeFileSystem();
    await fs.ensureDir('/a/b');
    await fs.atomicWrite('/a/b/c.json', '{}');
    expect(await fs.readString('/a/b/c.json'), '{}');
    await fs.removeRecursive('/a');
    expect(await fs.readString('/a/b/c.json'), isNull);
  });

  test('AgentLogger carries error and stackTrace like the host logger', () {
    final recorder = _FakeLogger();
    final AgentLogger logger = recorder;
    final error = StateError('boom');
    final trace = StackTrace.current;
    logger.warning('w', error: error, stackTrace: trace);
    logger.info('i');
    expect(recorder.lastLevel, 'info: i');
    expect(recorder.lastError, error);
  });
}

final class _FakeRosterActivity implements RosterActivityCapability {
  @override
  String rosterConfigPath({
    required String claudeConfigDir,
    required String cliTeamName,
  }) => '$claudeConfigDir/teams/$cliTeamName/config.json';

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  }) async => const {};

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) => workingByName[memberId] == true;
}

final class _FakeStat implements AgentFileStat {
  const _FakeStat({
    required this.exists,
    this.isFile = false,
    this.isDirectory = false,
    this.size,
    this.mtime,
  });

  @override
  final bool exists;
  @override
  final bool isFile;
  @override
  final bool isDirectory;
  @override
  final int? size;
  @override
  final DateTime? mtime;
}

final class _FakeFileSystem implements AgentFileSystem {
  final Map<String, String> files = {};
  final Set<String> dirs = {};

  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async =>
      const _FakeStat(exists: false);
  @override
  Future<String?> readString(String path) async => files[path];
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<int>?> readBytesRange(String path, int offset, int length) async =>
      const [1, 2, 3, 4];
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
  @override
  Future<List<AgentDirEntry>> listDirRecursive(String path) async => const [];
  @override
  Future<void> ensureDir(String path) async {
    dirs.add(path);
  }

  @override
  Future<void> atomicWrite(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> removeRecursive(String path) async {
    files.removeWhere((k, _) => k == path || k.startsWith('$path/'));
    dirs.removeWhere((d) => d == path || d.startsWith('$path/'));
  }
}

final class _FakeLogger implements AgentLogger {
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}

  Object? lastError;
  String? lastLevel;

  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {
    lastLevel = 'info: $message';
    if (error != null) lastError = error;
  }

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {
    lastLevel = 'warning: $message';
    if (error != null) lastError = error;
  }
}
