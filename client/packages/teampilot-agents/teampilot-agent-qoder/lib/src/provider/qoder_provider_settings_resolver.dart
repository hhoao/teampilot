import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Resolves Qoder providers from the app catalog for session launch.
/// Member binding wins, then the team default, then a lone catalogued
/// provider.
final class QoderProviderSettingsResolver {
  QoderProviderSettingsResolver({
    required this.catalog,
    this.cli = const AgentId('qoder'),
    String? toolKey,
  }) : _toolKey = toolKey ?? cli.value;

  final AppProviderCatalog catalog;
  final AgentId cli;
  final String _toolKey;

  Future<AppProviderConfig?> findById(String? providerId) async {
    final trimmed = providerId?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return catalog.findById(cli, trimmed);
  }

  Future<AppProviderConfig?> resolveForLaunch({
    required TeamProfile team,
    TeamMemberConfig? member,
  }) async {
    final selected = member;
    if (selected != null && selected.isValid) {
      final fromMember = await findById(selected.provider);
      if (fromMember != null) return fromMember;
    }
    final fromTeam = team.providerIdsByTool[_toolKey]?.trim() ?? '';
    if (fromTeam.isNotEmpty) {
      final byId = await findById(fromTeam);
      if (byId != null) return byId;
    }
    return resolveSole();
  }

  /// The single catalogued provider, if exactly one exists (standalone
  /// default).
  Future<AppProviderConfig?> resolveSole() async {
    final providers = await catalog.loadProviders(cli);
    return providers.length == 1 ? providers.first : null;
  }
}
