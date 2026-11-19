import '../models/app_provider_config.dart';
import '../models/team_config.dart';

/// Where effort is configured in TeamPilot UI.
enum EffortPickerPlacement { hidden, team, member, provider }

/// Inputs for catalog filtering and launch resolution.
class EffortResolveContext {
  const EffortResolveContext({
    this.team,
    this.member,
    this.provider,
    this.model = '',
  });

  final TeamProfile? team;
  final TeamMemberConfig? member;
  final AppProviderConfig? provider;
  final String model;
}

String resolveContextModel(EffortResolveContext context) {
  final explicit = context.model.trim();
  if (explicit.isNotEmpty) return explicit;
  final memberModel = context.member?.model.trim() ?? '';
  if (memberModel.isNotEmpty) return memberModel;
  return context.provider?.defaultModel.trim() ?? '';
}
