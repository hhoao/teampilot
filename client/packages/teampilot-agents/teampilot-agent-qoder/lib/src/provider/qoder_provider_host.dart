import 'package:flutter/widgets.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../capabilities/defaults.dart';
import '../qoder_flavor.dart';
import '../widgets/qoder_login_dialog.dart';
import '../widgets/qoder_provider_form_section.dart';
import 'qoder_auth_store.dart';
import 'qoder_provider.dart';
import 'qoder_provider_settings_resolver.dart';

int? _positiveInt(Object? raw) {
  final value = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString().trim() ?? '');
  return value == null || value <= 0 ? null : value;
}

/// App-supplied strings for the Qoder form section.
final class QoderFormLabels {
  const QoderFormLabels({
    required this.advancedOptionsLabel,
    required this.effortLabel,
    required this.contextWindowLabel,
    required this.contextWindowHint,
  });

  final String advancedOptionsLabel;
  final String effortLabel;
  final String contextWindowLabel;
  final String contextWindowHint;
}

/// Builds the CLI reasoning-effort picker (app widget).
typedef QoderEffortFieldBuilder =
    Widget Function(
      BuildContext context, {
      required String value,
      required String model,
      required AppProviderConfig provider,
      required ValueChanged<String> onChanged,
    });

/// Host side of the Qoder provider: per-session settings files and `.auth`
/// seeding, the login terminal, and the effort/context-window form fields.
final class QoderProviderHost
    implements
        ProviderSessionHomeHost,
        ProviderLoginHost,
        ProviderFormSectionHost {
  QoderProviderHost({
    required this.flavor,
    this.storage,
    this.catalog,
    this.formLabels,
    this.effortFieldBuilder,
    this.loginLabels,
    this.starter,
    this.hostEnvironment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment hostEnvironment;

  /// Distribution identity (global vs CN binary/account store).
  final QoderFlavor flavor;

  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  /// App-supplied form copy; null keeps the section hidden (pre-configure).
  final QoderFormLabels Function(BuildContext context)? formLabels;

  /// App-supplied effort picker; null keeps the section hidden.
  final QoderEffortFieldBuilder? effortFieldBuilder;

  /// App-supplied login copy + terminal transport.
  final QoderLoginLabels Function(BuildContext context)? loginLabels;
  final AgentTransportStarter? starter;

  AppProviderCatalog _catalogFor(SessionHomePaths catalog) {
    final injected = this.catalog;
    if (injected != null) return injected;
    final home = storage;
    if (home != null) {
      try {
        return hostEnvironment.providerCatalogForLaunch(
          storage: home,
          basePath: catalog.basePath,
          fs: catalog.fs,
        );
      } on StateError {
        // Bare bootstrap / tests that never installed the host factory.
      }
    }
    hostEnvironment.logger.warning(
      'QoderProviderHost: no AppProviderCatalog; provider settings will be '
      'skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

  // ---- ProviderFormSectionHost ----
  @override
  Widget buildExtraSection(
    BuildContext context,
    ProviderFormSectionProps props,
  ) {
    final labels = formLabels;
    final effortBuilder = effortFieldBuilder;
    if (labels == null || effortBuilder == null) {
      return const SizedBox.shrink();
    }
    final copy = labels(context);
    final effort = props.extra[QoderFormExtraKeys.effort]?.toString() ?? '';
    return QoderProviderFormSection(
      flavor: flavor,
      effort: effort,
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
      effortField: effortBuilder(
        context,
        value: effort,
        model: props.defaultModel,
        provider: AppProviderConfig(
          id: '${flavor.cli.value}-form',
          cli: flavor.cli,
          name: flavor.providerLabel,
          defaultModel: props.defaultModel,
        ),
        onChanged: (value) => props.onExtraChanged({
          ...props.extra,
          QoderFormExtraKeys.effort: value,
        }),
      ),
      advancedOptionsLabel: copy.advancedOptionsLabel,
      effortLabel: copy.effortLabel,
      contextWindowLabel: copy.contextWindowLabel,
      contextWindowHint: copy.contextWindowHint,
    );
  }

  // ---- ProviderLoginHost ----
  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final home = storage;
    final labels = loginLabels;
    final transport = starter;
    if (home == null || labels == null || transport == null) {
      throw StateError(
        'QoderProviderHost requires storage/labels/starter for the login '
        'dialog',
      );
    }
    final store = QoderAuthStore(
      fs: home.fs,
      basePath: home.paths.basePath,
      pathContext: home.fs.pathContext,
      namespace: flavor.authNamespace,
      useMachineFallback: flavor.allowMachineAuthFallback,
    );
    return QoderLoginDialog(
      executable: executable,
      arguments: const ['login'],
      store: store,
      providerId: provider.id,
      configDirEnvKey: flavor.configDirEnvKey,
      starter: transport,
      labels: labels(context),
    );
  }

  // ---- ProviderSessionHomeHost ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final delegate = ctx.paths;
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
      hostEnvironment.logger.warning(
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
        hostEnvironment.logger.warning(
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
      environment: hostEnvironment,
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
    final work = ctx.paths;
    final targetDir = work.joinWork(configDir, '.auth');
    final fs = work.fs;
    await fs.ensureDir(work.normalizeWork(targetDir));
    for (final name in const [
      QoderAuthStore.userFileName,
      QoderAuthStore.machineIdFileName,
    ]) {
      final from = store.pathContext.join(source, name);
      final to = work.joinWork(targetDir, name);
      final handled = await hostEnvironment.copyFilePrivate(
        fs: fs,
        source: from,
        destination: to,
      );
      if (!handled) {
        await fs.copyFile(from, to);
        store.restrictFile(to);
      }
    }
    return true;
  }

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final resolver = QoderProviderSettingsResolver(
      catalog: _catalogFor(ctx.catalog),
      cli: flavor.cli,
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

/// Safe empty catalog for bare bootstraps: no providers, nothing persisted.
final class _EmptyAppProviderCatalog implements AppProviderCatalog {
  const _EmptyAppProviderCatalog();

  @override
  Future<List<AppProviderConfig>> loadProviders(AgentId cli) async => const [];

  @override
  Future<AppProviderConfig?> findById(AgentId cli, String providerId) async =>
      null;

  @override
  Future<void> saveProviders(
    AgentId cli,
    List<AppProviderConfig> providers,
  ) async {}
}
