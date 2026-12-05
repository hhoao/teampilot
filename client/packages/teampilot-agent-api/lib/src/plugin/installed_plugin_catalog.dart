import '../agent_ports.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';


/// Loads the installed-plugin catalog (`plugins/plugins.json`) — the single
/// source plugin provisioners use to map enabled plugin ids to bundles.
abstract final class InstalledPluginCatalog {
  InstalledPluginCatalog._();

  static Future<List<Plugin>> load(
    AgentWritableFileSystem fs,
    String teampilotRoot,
  ) async {
    final ctx = pathContextForDataRoot(teampilotRoot);
    final path = ctx.join(teampilotRoot, 'plugins', 'plugins.json');
    final text = await fs.readString(path);
    if (text == null || text.trim().isEmpty) return const [];
    try {
      final root = (jsonDecode(text) as Map).cast<String, Object?>();
      return (root['plugins'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => Plugin.fromJson(m.cast<String, Object?>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
