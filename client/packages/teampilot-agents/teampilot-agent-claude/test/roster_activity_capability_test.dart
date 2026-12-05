import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test(
    'readMemberWorking parses members[].isActive via the injected port',
    () async {
      final fs = _FakeAgentFileSystem()
        ..files['/cfg/teams/my-team/config.json'] = jsonEncode({
          'members': [
            {'name': 'alice', 'isActive': true},
            {'name': 'bob', 'isActive': false},
            {'name': 'carol'},
          ],
        });
      final cap = ClaudeRosterActivityCapability(fs: fs);

      final working = await cap.readMemberWorking(
        configDir: '/cfg',
        teamName: 'my-team',
      );
      expect(working, {'alice': true, 'bob': false, 'carol': false});
      expect(
        cap.isMemberWorking(memberId: 'alice', workingByName: working),
        isTrue,
      );
      expect(
        cap.isMemberWorking(memberId: 'bob', workingByName: working),
        isFalse,
      );
      expect(
        cap.isMemberWorking(memberId: 'ghost', workingByName: working),
        isFalse,
      );
    },
  );

  test(
    'readMemberWorking returns empty map when the file is missing',
    () async {
      final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
      expect(
        await cap.readMemberWorking(configDir: '/cfg', teamName: 'none'),
        isEmpty,
      );
    },
  );

  test('rosterConfigPath joins via pathContext and a safe team segment', () {
    final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
    expect(
      cap.rosterConfigPath(configDir: '/cfg', teamName: 'My Team!'),
      '/cfg/teams/my-team-/config.json',
    );
  });
}

final class _FakeAgentFileSystem implements AgentFileSystem {
  final Map<String, String> files = {};

  @override
  p.Context get pathContext => p.posix;

  @override
  PathAddressing get addressing => PathAddressing.posix;

  @override
  Future<AgentFileStat> stat(String path) async => _Stat(
    exists: files.containsKey(path),
    mtime: files.containsKey(path) ? DateTime.utc(2026) : null,
  );

  @override
  Future<String?> readString(String path) async => files[path];

  @override
  Future<List<int>?> readBytes(String path) async => null;

  @override
  Future<List<int>?> readBytesRange(
    String path,
    int offset,
    int length,
  ) async => null;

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

final class _Stat implements AgentFileStat {
  const _Stat({required this.exists, this.mtime});

  @override
  final bool exists;
  @override
  bool get isFile => exists;
  @override
  bool get isDirectory => false;
  @override
  int? get size => null;
  @override
  final DateTime? mtime;
}
