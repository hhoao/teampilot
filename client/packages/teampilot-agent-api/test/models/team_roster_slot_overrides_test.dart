import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

void main() {
  test('TeamRosterSlotOverrides round-trips replicas 0', () {
    const o = TeamRosterSlotOverrides(replicas: 0);
    expect(o.toJson()['replicas'], 0);
    expect(TeamRosterSlotOverrides.fromJson(o.toJson()).replicas, 0);
  });

  test('TeamRosterSlotOverrides omits replicas when 1', () {
    expect(
      const TeamRosterSlotOverrides().toJson().containsKey('replicas'),
      isFalse,
    );
  });

  test('roster slot JSON does not persist launch security policy', () {
    const overrides = TeamRosterSlotOverrides();

    expect(overrides.toJson().containsKey('launchSecurityPolicy'), isFalse);
  });
}
