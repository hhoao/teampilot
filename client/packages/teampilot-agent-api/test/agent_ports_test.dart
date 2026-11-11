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
  @override
  p.Context get pathContext => p.posix;
  @override
  Future<AgentFileStat> stat(String path) async =>
      const _FakeStat(exists: false);
  @override
  Future<String?> readString(String path) async => null;
  @override
  Future<List<int>?> readBytes(String path) async => null;
  @override
  Future<List<AgentDirEntry>> listDir(String path) async => const [];
}
