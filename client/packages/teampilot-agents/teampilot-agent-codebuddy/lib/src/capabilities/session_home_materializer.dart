import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/codebuddy_auth_store.dart';
import '../provider/codebuddy_models_service.dart';
import '../provider/codebuddy_provider_settings_resolver.dart';
import '../provider/codebuddy_provider.dart';
import '../provider/codebuddy_region.dart';
import 'defaults.dart';

/// Session-home assembly for codebuddy.
final class CodebuddySessionHomeMaterializer
    implements SessionHomeMaterializer {
  const CodebuddySessionHomeMaterializer({
    this.storage,
    this.catalog,
    this.modelsService,
  });

  final AgentHomeStorage? storage;
  final AppProviderCatalog? catalog;
  final CodebuddyModelsService? modelsService;

  static const configDirEnvKey = 'CODEBUDDY_CONFIG_DIR';

  CodebuddyAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return CodebuddyAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
    );
  }

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('codebuddy').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    await CodebuddyRegion.clearCachedRegion(delegate.fs, configDir);

    final environment = <String, String>{configDirEnvKey: configDir};
    final settingsPath = delegate.joinWork(configDir, 'settings.json');
    final settings = await delegate.readSettingsFile(settingsPath);

    final denyTools = _mixedNativeTeamDenyTools(ctx);
    if (denyTools.isNotEmpty) {
      _mergePermissionsDeny(settings, denyTools);
    }

    final provider = await _resolveLaunchProvider(ctx);
    if (provider == null) {
      if (denyTools.isNotEmpty) {
        await _writeSettings(delegate, settingsPath, settings, ctx);
      }
      return SessionHomeContribution(environment: environment);
    }

    final accountEnv = await _authStore?.accountEnvironment(provider.id);
    if (accountEnv != null) environment.addAll(accountEnv);

    final model = _resolveModel(ctx, provider);
    if (model.isNotEmpty) {
      settings['model'] = model;
    }
    final effort = _resolveEffort(provider, model);
    if (effort.isNotEmpty) {
      settings['reasoningEffort'] = effort;
    }

    await _writeSettings(delegate, settingsPath, settings, ctx);

    final apiKey = provider.apiKey.trim();
    if (apiKey.isNotEmpty) {
      environment['CODEBUDDY_API_KEY'] = apiKey;
    }
    final baseUrl = provider.baseUrl.trim();
    if (baseUrl.isNotEmpty) {
      environment['CODEBUDDY_BASE_URL'] = baseUrl;
    }
    if (baseUrl.isNotEmpty && model.isNotEmpty) {
      await delegate.writeJsonIfChanged(
        delegate.joinWork(configDir, 'models.json'),
        _modelsPayload(provider: provider, model: model),
      );
    }

    return SessionHomeContribution(environment: environment);
  }

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final catalog = this.catalog;
    if (catalog == null) return null;
    final resolver = CodebuddyProviderSettingsResolver(catalog: catalog);
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final member = ctx.member;
    final fromMember = member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final provider = await resolver.findById(fromMember);
      if (provider != null) return provider;
      // A session pinned to a provider id must never silently launch another
      // account: falling back here would run (and bill) the official default.
      throw StateError('codebuddy provider not found: id=$fromMember');
    }
    final official = ctx.resolvedProviderId?.trim().isNotEmpty == true
        ? ctx.resolvedProviderId
        : 'codebuddy';
    final byId = await resolver.findById(official);
    if (byId != null) return byId;
    return resolver.resolveSole();
  }

  String _resolveModel(SessionHomeContext ctx, AppProviderConfig provider) {
    final fromMember = ctx.member?.model.trim() ?? '';
    if (fromMember.isNotEmpty) return fromMember;
    return '';
  }

  bool _isApplicable(String model) {
    final service = modelsService;
    if (service != null && service.hasLoadedCatalog) {
      return service.liveEffortOptions(model).isNotEmpty;
    }
    return CodebuddyModelCatalog.effortByModel.containsKey(model.trim());
  }

  String _resolveEffort(AppProviderConfig provider, String model) {
    if (!_isApplicable(model)) return '';
    return provider.config['reasoningEffort']?.toString().trim() ?? '';
  }

  Map<String, Object?> _modelsPayload({
    required AppProviderConfig provider,
    required String model,
  }) {
    final baseUrl = provider.baseUrl.trim();
    final url = baseUrl.endsWith('/chat/completions')
        ? baseUrl
        : '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions';
    return {
      'models': [
        <String, Object?>{
          'id': model,
          'name': model,
          'vendor': provider.name.trim().isEmpty ? 'custom' : provider.name,
          'apiKey': r'${CODEBUDDY_API_KEY}',
          'url': url,
          'supportsToolCall': true,
          'supportsImages': true,
        },
      ],
      'availableModels': [model],
    };
  }
}

Future<void> _writeSettings(
  SessionHomeDelegate delegate,
  String settingsPath,
  Map<String, Object?> settings,
  SessionHomeContext ctx,
) {
  return delegate.writeSettingsFile(
    settingsPath,
    settings,
    tool: const AgentId('codebuddy').value,
    teamId: ctx.team?.id,
    workspaceId: ctx.workspaceId,
  );
}

List<String> _mixedNativeTeamDenyTools(SessionHomeContext ctx) {
  if (ctx.isSimple || ctx.team?.teamMode != TeamMode.mixed) return const [];
  final member = ctx.member;
  return mixedDenyToolsForCodebuddy(
    isLead: member != null && TeamMemberNaming.isTeamLead(member),
  );
}

void _mergePermissionsDeny(
  Map<String, Object?> settings,
  List<String> denyTools,
) {
  final current = settings['permissions'];
  final permissions = current is Map
      ? Map<String, Object?>.from(current)
      : <String, Object?>{};
  final existing = permissions['deny'];
  final merged = <String>{
    if (existing is List) ...existing.whereType<String>(),
    ...denyTools,
  };
  permissions['deny'] = merged.toList(growable: false);
  settings['permissions'] = permissions;
}
