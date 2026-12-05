import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/l10n/app_localizations.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/storage/launch_profile_provisioner.dart';
import 'package:teampilot/utils/team/launch_profile_display_name.dart';

void main() {
  final l10n = AppLocalizationsEn();

  test('built-in team ids use l10n names', () {
    final native = TeamProfile(
      id: LaunchProfileProvisioner.defaultNativeTeamId,
      name: 'Native',
    );
    expect(
      launchProfileDisplayName(l10n, native),
      l10n.homeWorkspace.defaultNativeTeamName,
    );
  });

  test('custom team uses persisted name', () {
    final team = TeamProfile(id: 'custom', name: 'My Team');
    expect(launchProfileDisplayName(l10n, team), 'My Team');
  });
}
