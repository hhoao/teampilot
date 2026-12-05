import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

/// Resolves CodeBuddy providers from the app catalog for session launch and
/// headless provisioning. Member binding wins, then the team default, then a
/// lone provider in the catalog.
final class CodebuddyProviderSettingsResolver {
  const CodebuddyProviderSettingsResolver({required this.catalog});

  final AppProviderCatalog catalog;

  Future<AppProviderConfig?> findById(String? providerId) async {
    final trimmed = providerId?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return catalog.findById(const AgentId('codebuddy'), trimmed);
  }

  Future<String?> resolveProviderId(
    TeamProfile team, {
    TeamMemberConfig? member,
  }) async {
    final fromTeam = team.providerIdsByTool['codebuddy']?.trim() ?? '';
    if (fromTeam.isNotEmpty) return fromTeam;

    final selected = member;
    if (selected != null && selected.isValid) {
      final fromMember = selected.provider.trim();
      if (fromMember.isNotEmpty && await findById(fromMember) != null) {
        return fromMember;
      }
    }

    for (final rosterMember in team.members) {
      final fromMember = rosterMember.provider.trim();
      if (fromMember.isEmpty) continue;
      if (await findById(fromMember) != null) return fromMember;
    }

    final providers = await catalog.loadProviders(const AgentId('codebuddy'));
    if (providers.length == 1) return providers.first.id;
    return null;
  }

  /// Provider for the process about to launch: member binding, then team
  /// default.
  Future<AppProviderConfig?> resolveForLaunch({
    required TeamProfile team,
    TeamMemberConfig? member,
  }) async {
    final selected = member;
    if (selected != null && selected.isValid) {
      final fromMember = await findById(selected.provider);
      if (fromMember != null) return fromMember;
    }

    final teamId = await resolveProviderId(team, member: member);
    if (teamId != null) return findById(teamId);

    return null;
  }

  /// The single catalogued provider, if exactly one exists (standalone
  /// default).
  Future<AppProviderConfig?> resolveSole() async {
    final providers = await catalog.loadProviders(const AgentId('codebuddy'));
    if (providers.length == 1) return providers.first;
    return null;
  }
}
