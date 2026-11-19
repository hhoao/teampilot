import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'runtime_layout.dart';

final class WorkspaceCliCache {
  WorkspaceCliCache({required this.layout});

  final RuntimeLayout layout;

  static const sharedProviderKey = '_shared';

  /// Cache rel paths of the mirrors each agent's `CacheLayoutCapability`
  /// declares. Kept here as the one place storage tests can name them; the
  /// bindings themselves live with the agent packages.
  static const cursorPluginsCacheRel = 'plugins/cache';
  static const cursorStatsigRel = 'statsig-cache.json';
  static const codexTmpPluginsCacheRel = 'tmp-plugins';
  static const codexPluginsCacheRel = 'plugins-cache';
  static const codexRemoteCatalogCacheRel = 'remote-plugin-catalog';

  static String providerKey(String? providerId) {
    final trimmed = providerId?.trim() ?? '';
    return trimmed.isEmpty ? sharedProviderKey : trimmed;
  }

  p.Context get _ctx => layout.pathContext;

  String globalRoot({required String tool, String? providerId}) => _ctx.join(
    layout.teampilotRoot,
    'workspace',
    'cache',
    'cli',
    tool.trim(),
    providerKey(providerId),
  );

  String globalEntryPath({
    required String tool,
    String? providerId,
    required String cacheRel,
  }) => _ctx.join(globalRoot(tool: tool, providerId: providerId), cacheRel);

  String workspaceToolRelPath({
    required String workspaceId,
    required String tool,
    required String toolRel,
  }) => _ctx.join(layout.workspaceConfigToolDir(workspaceId, tool), toolRel);

  /// Resolves the cache bindings an agent package declares.
  ///
  /// Installed by the host at startup (the registry lives in the app).
  static List<CliCacheBinding> Function(AgentIdentityRef tool)? bindingLookup;

  static List<CliCacheBinding> bindingFor(AgentIdentityRef tool) =>
      bindingLookup?.call(tool) ?? const [];
}
