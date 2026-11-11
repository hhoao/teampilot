import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_claude/teampilot_agent_claude.dart';

void main() {
  test('readMemberWorking parses members[].isActive via the injected port',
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
      claudeConfigDir: '/cfg',
      cliTeamName: 'my-team',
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
  });

  test('readMemberWorking returns empty map when the file is missing',
      () async {
    final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
    expect(
      await cap.readMemberWorking(
        claudeConfigDir: '/cfg',
        cliTeamName: 'none',
      ),
      isEmpty,
    );
  });

  test('rosterConfigPath uses joinAll and a safe team segment', () {
    final cap = ClaudeRosterActivityCapability(fs: _FakeAgentFileSystem());
    expect(
      cap.rosterConfigPath(claudeConfigDir: '/cfg', cliTeamName: 'My Team!'),
      '/cfg/teams/my-team-/config.json',
    );
  });
}

final class _FakeAgentFileSystem implements AgentFileSystem {
  final Map<String, String> files = {};

  @override
  String joinAll(Iterable<String> parts) => parts.join('/');

  @override
  Future<AgentFileStat> stat(String path) async => AgentFileStat(
    exists: files.containsKey(path),
    mtime: files.containsKey(path) ? DateTime.utc(2026) : null,
  );

  @override
  Future<String?> readString(String path) async => files[path];
}
