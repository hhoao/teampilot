import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../../../../l10n/l10n_extensions.dart';
import '../../../terminal/terminal_transport_starter.dart';

import '../../../../widgets/home_storage_scope.dart';
import '../../../../repositories/app_provider_repository.dart';
import '../../../storage/home_storage.dart';
import '../../../io/filesystem.dart';
import '../../registry/config_profile/config_profile_context.dart';

import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

final class CodebuddyProviderHost
    implements ProviderSessionHomeHost, ProviderLoginHost {
  CodebuddyProviderHost({required this.storage, this.modelsService});

  final HomeStorage? storage;
  final CodebuddyModelsService? modelsService;

  static const configDirEnvKey = 'CODEBUDDY_CONFIG_DIR';

  @override
  String get loginExecutableName => 'codebuddy';

  @override
  List<String> get loginArguments => const [];

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final storage = homeStorageOf(context);
    final store = CodebuddyAuthStore(
      fs: storage.fs,
      basePath: storage.paths.basePath,
      pathContext: storage.fs.pathContext,
    );
    final l10n = context.l10n;
    return CodebuddyLoginDialog(
      executable: executable,
      arguments: loginArguments,
      store: store,
      providerId: provider.id,
      starter: defaultTransportStarter,
      labels: CodebuddyLoginLabels(
        title: l10n.codebuddy.credentialsLoginTitle,
        intro: l10n.codebuddy.credentialsLoginIntro,
        starting: l10n.codebuddy.credentialsLoginStarting,
        failed: (error) => l10n.codebuddy.credentialsLoginFailed(error: error),
        exited: l10n.codebuddy.credentialsLoginExited,
        cancel: l10n.codebuddy.credentialsCancel,
        sendLogin: l10n.codebuddy.credentialsSendLogin,
        done: l10n.codebuddy.credentialsDone,
        retry: l10n.codebuddy.credentialsRetry,
      ),
    );
  }

  CodebuddyAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return CodebuddyAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
    );
  }

  // ---- Session-home materialization ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths as ConfigProfileDelegate;
    final configDir = delegate.sessionToolDir(
      ctx.scope.workspaceId,
      ctx.scope.sessionId,
      const AgentId('codebuddy').value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    // The CLI caches the region it resolved in this config dir and lets that
    // cache outrank the login's own domain. The dir outlives account
    // switches, so the region must be resolved afresh on every launch.
    await CodebuddyRegion.clearCachedRegion(delegate.fs, configDir);

    final environment = <String, String>{configDirEnvKey: configDir};
    final settingsPath = delegate.joinWork(configDir, 'settings.json');
    final settings = await delegate.readSettingsFile(settingsPath);

    // The mixed-team deny list is independent of the provider row: a seat
    // that falls back to the machine login must still lose the CLI's native
    // team tools.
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
    // Custom endpoints need a models.json row (OpenAI-compatible only); the
    // key is referenced by env name so it is never persisted to disk.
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
    final home = storage;
    if (home == null) return null;
    final resolver = CodebuddyProviderSettingsResolver(
      catalog: AppProviderRepository(
        basePath: (ctx.catalog as ConfigProfilePaths).basePath,
        fs: (ctx.catalog as ConfigProfilePaths).fs,
        storage: home,
      ),
    );
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final member = ctx.member;
    final fromMember = member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final provider = await resolver.findById(fromMember);
      if (provider != null) return provider;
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
    // No model chosen anywhere → leave settings.model untouched so the CLI's
    // own account default applies.
    return provider.defaultModel.trim();
  }

  /// Only an explicitly configured effort is written: the CLI/account default
  /// must win when the user never chose one (picking `xhigh` silently would
  /// make every turn dramatically more expensive).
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
  ConfigProfileDelegate delegate,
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

/// Native-team tools to remove from this seat's settings.
///
/// Only mixed TeamPilot teams replace the CLI's own coordination tools with
/// teammate-bus; personal sessions and other modes keep the full CLI surface.
List<String> _mixedNativeTeamDenyTools(SessionHomeContext ctx) {
  if (ctx.isSimple || ctx.team?.teamMode != TeamMode.mixed) return const [];
  final member = ctx.member;
  return mixedDenyToolsForCodebuddy(
    isLead: member != null && TeamMemberNaming.isTeamLead(member),
  );
}

/// Merges [denyTools] into `settings.permissions.deny`, preserving user rules.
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

final _emptyCatalogUpdates = _EmptyListenable();

final class _EmptyListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
