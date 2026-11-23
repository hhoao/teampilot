import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Team default launch configuration mode (preset-backed or custom fields).
enum TeamLaunchConfigKind { preset, custom }

TeamLaunchConfigKind teamLaunchConfigKind(TeamProfile team) {
  return team.activePresetId != null
      ? TeamLaunchConfigKind.preset
      : TeamLaunchConfigKind.custom;
}

String teamLaunchPresetToken(TeamProfile team) => team.activePresetId ?? '';
