import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Resolves Claude Code settings from the Claude provider catalog.
class ClaudeProviderSettingsResolver {
  const ClaudeProviderSettingsResolver({
    required this.catalog,
    this.generator = const ToolConfigGenerator(),
  });

  final AppProviderCatalog catalog;
  final ToolConfigGenerator generator;

  Future<Map<String, Object?>?> resolve(String? providerId) async {
    final trimmed = providerId?.trim() ?? '';
    if (trimmed.isEmpty) return null;

    final provider = await catalog.findById(
      const AgentId('claude'),
      trimmed,
    );
    if (provider == null) return null;
    return generator.buildClaudeSettings(provider);
  }

  Future<String?> resolveProviderId(
    TeamProfile team, {
    List<CliPreset> globalPresets = const [],
  }) async {
    final normalized = team.normalizedLaunchConfig();
    if (teamLaunchShape(normalized) == TeamLaunchShape.preset) {
      final presetId = normalized.activePresetId?.trim() ?? '';
      for (final preset in globalPresets) {
        if (preset.id == presetId) {
          final fromPreset = preset.provider.trim();
          return fromPreset.isNotEmpty ? fromPreset : null;
        }
      }
      return null;
    }

    final fromTeam = normalized.providerIdsByTool['claude']?.trim() ?? '';
    if (fromTeam.isNotEmpty) return fromTeam;

    for (final member in normalized.members) {
      final fromMember = member.provider.trim();
      if (fromMember.isNotEmpty) {
        final provider = await catalog.findById(
          const AgentId('claude'),
          fromMember,
        );
        if (provider != null) return fromMember;
      }
    }

    final claudeProviders = await _listClaudeProviders();
    if (claudeProviders.length == 1) return claudeProviders.first.id;
    return null;
  }

  /// Team-level Claude settings from the active launch shape only.
  Future<Map<String, Object?>?> resolveTeamClaudeSettings(
    TeamProfile team, {
    List<CliPreset> globalPresets = const [],
  }) async {
    return resolve(await resolveProviderId(team, globalPresets: globalPresets));
  }

  /// Member settings: launch-resolved [member] provider, then [teamClaudeSettings].
  Future<Map<String, Object?>?> resolveMemberClaudeSettings({
    required TeamProfile team,
    required TeamMemberConfig member,
    Map<String, Object?>? teamClaudeSettings,
    List<CliPreset> globalPresets = const [],
  }) async {
    final fromMember = await resolve(member.provider);
    if (fromMember != null) return fromMember;

    if (teamClaudeSettings != null) return teamClaudeSettings;

    return resolveTeamClaudeSettings(team, globalPresets: globalPresets);
  }

  Future<List<AppProviderConfig>> _listClaudeProviders() async {
    return catalog.loadProviders(const AgentId('claude'));
  }
}
