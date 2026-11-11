import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('AgentFileStat is a pure-Dart projection of FsStat (exists/mtime)', () {
    final mtime = DateTime.utc(2026, 1, 2, 3, 4);
    final present = AgentFileStat(exists: true, mtime: mtime);
    final missing = const AgentFileStat(exists: false);
    expect(present.exists, isTrue);
    expect(present.mtime, mtime);
    expect(missing.exists, isFalse);
    expect(missing.mtime, isNull);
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
  }) =>
      '$claudeConfigDir/teams/$cliTeamName/config.json';

  @override
  Future<Map<String, bool>> readMemberWorking({
    required String claudeConfigDir,
    required String cliTeamName,
  }) async =>
      const {};

  @override
  bool isMemberWorking({
    required String memberId,
    required Map<String, bool> workingByName,
  }) =>
      workingByName[memberId] == true;
}
