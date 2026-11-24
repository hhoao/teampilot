import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';
import '../../../../l10n/l10n_extensions.dart';
import '../../../terminal/terminal_transport_starter.dart';
import '../../../../widgets/app_provider/cli_effort_picker_field.dart';

import '../../../../repositories/app_provider_repository.dart';
import '../../../../utils/logging/logger_utils.dart';
import '../../../../widgets/home_storage_scope.dart';
import '../../../chat/launch/staging/manifest/work_plane_paths.dart';
import '../../../io/filesystem.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/config_profile/config_profile_context.dart';



int? _positiveInt(Object? raw) {
  final value = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString().trim() ?? '');
  return value == null || value <= 0 ? null : value;
}

/// Host side of the Qoder provider: per-session settings files and `.auth`
/// seeding, the login terminal, and the effort/context-window form fields.
final class QoderProviderHost
    implements
        ProviderSessionHomeHost,
        ProviderLoginHost,
        ProviderFormSectionHost {
  QoderProviderHost({required this.storage, required this.flavor});

  final HomeStorage? storage;

  /// Distribution identity (global vs CN binary/account store).
  final QoderFlavor flavor;

  // ---- ProviderFormSectionHost ----
  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    return QoderProviderFormSection(
      flavor: flavor,
      effort: props.extra[QoderFormExtraKeys.effort]?.toString() ?? '',
      contextWindow:
          props.extra[QoderFormExtraKeys.contextWindow]?.toString() ?? '',
      defaultModel: props.defaultModel,
      onEffortChanged: (value) => props.onExtraChanged({
        ...props.extra,
        QoderFormExtraKeys.effort: value,
      }),
      onContextWindowChanged: (value) => props.onExtraChanged({
        ...props.extra,
        QoderFormExtraKeys.contextWindow: value,
      }),
      effortField: CliEffortPickerField(
        cli: flavor.cli,
        value: props.extra[QoderFormExtraKeys.effort]?.toString() ?? '',
        model: props.defaultModel,
        provider: AppProviderConfig(
          id: '${flavor.cli.value}-form',
          cli: flavor.cli.agentId,
          name: flavor.providerLabel,
          defaultModel: props.defaultModel,
        ),
        onChanged: (value) => props.onExtraChanged({
          ...props.extra,
          QoderFormExtraKeys.effort: value,
        }),
      ),
      advancedOptionsLabel: context.l10n.appProvider.advancedOptions,
      effortLabel: context.l10n.provider.effortLevel,
      contextWindowLabel: context.l10n.qoder.contextWindow,
      contextWindowHint: context.l10n.qoder.contextWindowHint,
    );
  }

  // ---- ProviderLoginHost ----
  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final storage = homeStorageOf(context);
    final store = QoderAuthStore(
      fs: storage.fs,
      basePath: storage.paths.basePath,
      pathContext: storage.fs.pathContext,
      namespace: flavor.authNamespace,
      useMachineFallback: flavor.allowMachineAuthFallback,
    );
    final l10n = context.l10n;
    return QoderLoginDialog(
      executable: executable,
      arguments: const ['login'],
      store: store,
      providerId: provider.id,
      configDirEnvKey: flavor.configDirEnvKey,
      starter: defaultTransportStarter,
      labels: QoderLoginLabels(
        title: l10n.qoder.credentialsLoginTitle,
        intro: l10n.qoder.credentialsLoginIntro,
        starting: l10n.qoder.credentialsLoginStarting,
        failed: (error) => l10n.qoder.credentialsLoginFailed(error: error),
        signedIn: l10n.qoder.credentialsSignedIn,
        exited: l10n.qoder.credentialsLoginExited,
        cancel: l10n.qoder.credentialsCancel,
        relaunch: l10n.qoder.credentialsRelaunch,
        done: l10n.qoder.credentialsDone,
      ),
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
      flavor.cli.value,
      memberId: ctx.scope.memberId,
    );
    await delegate.fs.ensureDir(configDir);
    // Resolve first: a seat bound only by the team default must seed that
    // account, not fall back to the machine login.
    final provider = await _resolveLaunchProvider(ctx);
    final providerId = provider?.id.trim() ?? ctx.member?.provider.trim() ?? '';
    final authStore = _authStore;
    if (authStore == null) {
      AppLogger.instance.w(
        'qoder: auth store unavailable; session .auth not seeded '
        '(provider "$providerId")',
      );
    } else {
      final seeded = ctx.crossMachine
          ? await _seedCrossMachineAuth(
              ctx,
              store: authStore,
              configDir: configDir,
              providerId: providerId,
            )
          : await authStore.seedSessionAuth(
              providerId: providerId,
              sessionConfigDir: configDir,
            );
      if (!seeded) {
        AppLogger.instance.w(
          'qoder: session .auth not seeded; the session will need a sign-in '
          '(provider "$providerId")',
        );
      }
    }
    final environment = <String, String>{flavor.configDirEnvKey: configDir};

    final settingsPath = delegate.joinWork(configDir, 'settings.json');
    final settings = await delegate.readSettingsFile(settingsPath);
    final denyTools = _mixedNativeTeamDenyTools(ctx);
    if (denyTools.isNotEmpty) _mergePermissionsDeny(settings, denyTools);

    final model = _resolveModel(ctx, provider);
    if (model.isNotEmpty) settings['model'] = model;
    final effort = provider?.config['reasoningEffort']?.toString().trim() ?? '';
    if (effort.isNotEmpty) settings['reasoningEffort'] = effort;
    final contextWindow = _positiveInt(provider?.config['contextWindow']);
    if (contextWindow != null) settings['contextWindow'] = contextWindow;

    await delegate.writeSettingsFile(
      settingsPath,
      settings,
      tool: flavor.cli.value,
      teamId: ctx.team?.id,
      workspaceId: ctx.workspaceId,
    );
    return SessionHomeContribution(environment: environment);
  }

  QoderAuthStore? get _authStore {
    final home = storage;
    if (home == null) return null;
    return QoderAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
      machineHome: home.home,
      namespace: flavor.authNamespace,
      useMachineFallback: flavor.allowMachineAuthFallback,
    );
  }

  /// Copies `<source>/.auth/{user,machine_id}` onto the work plane.
  ///
  /// Reads stay on the control plane ([QoderAuthStore.authSourceDir]); the
  /// writes go through the work-plane fs so the manifest flushes them to the
  /// SSH seat. Overlay reads fall through to the control plane, so a remote
  /// marker/keep check is not observable — every connect re-copies the current
  /// control-plane source.
  Future<bool> _seedCrossMachineAuth(
    SessionHomeContext ctx, {
    required QoderAuthStore store,
    required String configDir,
    required String providerId,
  }) async {
    final source = await store.authSourceDir(providerId);
    if (source == null) return false;
    final targetDir = (ctx.paths as ConfigProfileDelegate).joinWork(
      configDir,
      '.auth',
    );
    final fs = (ctx.paths as ConfigProfileDelegate).fs;
    await ensureWorkDir(fs, targetDir);
    for (final name in const [
      QoderAuthStore.userFileName,
      QoderAuthStore.machineIdFileName,
    ]) {
      final from = store.pathContext.join(source, name);
      final to = (ctx.paths as ConfigProfileDelegate).joinWork(targetDir, name);
      if (fs is OverlayFilesystem) {
        // Staged into the tar with mode 0600.
        await fs.copyFilePrivate(from, to);
      } else {
        await fs.copyFile(from, to);
        store.restrictFile(to);
      }
    }
    return true;
  }

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final home = storage;
    if (home == null) return null;
    final resolver = QoderProviderSettingsResolver(
      catalog: AppProviderRepository(
        basePath: (ctx.catalog as ConfigProfilePaths).basePath,
        fs: (ctx.catalog as ConfigProfilePaths).fs,
        storage: home,
      ),
      cli: flavor.cli.agentId,
    );
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final fromMember = ctx.member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final byId = await resolver.findById(fromMember);
      if (byId != null) return byId;
    }
    final resolved = ctx.resolvedProviderId?.trim() ?? '';
    if (resolved.isNotEmpty) {
      final byId = await resolver.findById(resolved);
      if (byId != null) return byId;
    }
    final official = await resolver.findById(flavor.providerId);
    return official ?? resolver.resolveSole();
  }

  String _resolveModel(SessionHomeContext ctx, AppProviderConfig? provider) {
    final fromMember = ctx.member?.model.trim() ?? '';
    if (fromMember.isNotEmpty) return fromMember;
    // No model chosen anywhere → leave settings.model untouched so the CLI's
    // own account default applies.
    return provider?.defaultModel.trim() ?? '';
  }
}

List<String> _mixedNativeTeamDenyTools(SessionHomeContext ctx) {
  if (ctx.isSimple || ctx.team?.teamMode != TeamMode.mixed) return const [];
  final member = ctx.member;
  return mixedDenyToolsForQoder(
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
  permissions['deny'] = <String>{
    if (existing is List) ...existing.whereType<String>(),
    ...denyTools,
  }.toList(growable: false);
  settings['permissions'] = permissions;
}
