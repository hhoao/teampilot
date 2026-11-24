import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'cursor_provider_settings_resolver.dart';

/// Resolves the cursor provider id for a session from a provider catalog.
Future<String?> resolveCursorProviderId(
  CliSessionInitContext ctx,
  AppProviderCatalog catalog,
) async {
  final settings = CursorProviderSettingsResolver(catalog: catalog);
  final fromLaunch = ctx.resolvedProviderId?.trim() ?? '';
  if (fromLaunch.isNotEmpty) {
    final provider = await settings.findById(fromLaunch);
    if (provider != null) return fromLaunch;
  }
  final team = ctx.team;
  if (team == null) return null;
  TeamMemberConfig? member;
  for (final candidate in team.members) {
    if (candidate.id == ctx.memberId) {
      member = candidate;
      break;
    }
  }
  return settings.resolveProviderId(team, member: member);
}
