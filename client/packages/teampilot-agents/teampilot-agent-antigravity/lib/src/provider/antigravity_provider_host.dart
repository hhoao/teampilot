import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../widgets/antigravity_login_dialog.dart';
import '../widgets/antigravity_remote_login_dialog.dart';
import 'acp_token_seed.dart';
import 'antigravity_auth_mode.dart';
import 'antigravity_model_catalog.dart';
import 'antigravity_provider_settings_resolver.dart';

/// Host side of the Antigravity provider: per-session settings files under the
/// isolated `HOME`, and the `agy` login terminal (local or SSH).
final class AntigravityProviderHost
    implements ProviderSessionHomeHost, ProviderLoginHost {
  AntigravityProviderHost({
    this.storage,
    this.catalog,
    this.labels,
    this.adapterInstaller,
    this.environment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment environment;

  /// Home control-plane storage injected at registry construction; required to
  /// read the provider catalog and to host the local login terminal.
  final AgentHomeStorage? storage;

  /// Provider catalog injected at registry construction.
  final AppProviderCatalog? catalog;

  /// App-supplied login copy.
  final AntigravityLoginLabels Function(BuildContext context)? labels;

  /// Resolves the installed ACP adapter used for the in-app sign-in.
  final AcpAdapterInstaller? adapterInstaller;

  static const _modelProviderApiKey = 'gemini';

  AppProviderCatalog _catalogFor(SessionHomePaths catalog) {
    final injected = this.catalog;
    if (injected != null) return injected;
    final home = storage;
    if (home != null) {
      try {
        return environment.providerCatalogForLaunch(
          storage: home,
          basePath: catalog.basePath,
          fs: catalog.fs,
        );
      } on StateError {
        // Bare bootstrap / tests that never installed the host factory.
      }
    }
    environment.logger.warning(
      'AntigravityProviderHost: no AppProviderCatalog; provider settings will '
      'be skipped',
    );
    return const _EmptyAppProviderCatalog();
  }

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final labels = this.labels;
    if (labels == null) {
      throw StateError('AntigravityProviderHost requires labels');
    }
    final copy = labels(context);
    final ssh = environment.sshLoginContext?.call(
      context,
      tool: const AgentId('antigravity'),
      executable: executable,
    );
    if (ssh != null) {
      return AntigravityRemoteLoginDialog(
        provider: provider,
        executable: executable,
        profile: ssh.profile,
        openSession: ssh.openSession,
        locateExecutable: ssh.locateExecutable,
        labels: copy,
      );
    }

    final home = storage;
    final installer = adapterInstaller;
    if (home == null || installer == null) {
      throw StateError(
        'AntigravityProviderHost requires storage/adapterInstaller for the '
        'local login dialog',
      );
    }
    return AntigravityLoginDialog(
      provider: provider,
      storage: home,
      adapterInstaller: installer,
      labels: copy,
    );
  }

  // ---- ProviderCredentialCapability probe support ----
  /// Reports whether a usable ACP token exists for [provider].
  ///
  /// Checks TeamPilot's persistent sign-in directory first, then a token the
  /// user created by running the adapter directly against `~/.gemini`.
  Future<CredentialProbe> probeCredential(AppProviderConfig provider) async {
    final home = storage;
    if (home == null) {
      return CredentialProbe(
        providerId: provider.id,
        status: CredentialStatus.missing,
        credentialPath: '',
      );
    }
    final pc = home.fs.pathContext;
    final candidates = <String>[
      pc.join(
        home.rootPath,
        'cli-login',
        'antigravity',
        _safeSegment(provider.id),
        'home',
        '.gemini',
        'antigravity-acp',
        antigravityAcpTokenFileName,
      ),
      if (home.home.trim().isNotEmpty)
        pc.join(
          home.home.trim(),
          '.gemini',
          'antigravity-acp',
          antigravityAcpTokenFileName,
        ),
    ];
    for (final path in candidates) {
      final stat = await home.fs.stat(path);
      if (stat.isFile) {
        return CredentialProbe(
          providerId: provider.id,
          status: CredentialStatus.ready,
          credentialPath: path,
        );
      }
    }
    return CredentialProbe(
      providerId: provider.id,
      status: CredentialStatus.missing,
      credentialPath: '',
    );
  }

  // ---- ProviderSessionHomeHost ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths;
    final fs = paths.fs;
    final pc = paths.pathContext;
    final toolDir = paths.sessionToolDir(
      ctx.workspaceId,
      ctx.sessionId,
      const AgentId('antigravity').value,
      memberId: ctx.memberId,
    );
    final home = pc.join(toolDir, 'home');
    final cliDir = pc.join(home, '.gemini', 'antigravity-cli');
    final acpDir = pc.join(home, '.gemini', 'antigravity-acp');
    await fs.ensureDir(cliDir);
    await fs.ensureDir(acpDir);

    final provider = await _resolveLaunchProvider(ctx);
    final authMode = resolveAntigravityAuthMode(provider);
    final model = _resolveModel(ctx, provider);

    await _mergeJson(
      fs,
      pc.join(cliDir, 'settings.json'),
      {
        if (model.isNotEmpty) 'model': model,
        if (authMode == AntigravityAuthMode.geminiApiKey)
          'modelProvider': _modelProviderApiKey,
      },
      remove: [
        if (authMode != AntigravityAuthMode.geminiApiKey) 'modelProvider',
      ],
    );
    await _mergeJson(fs, pc.join(acpDir, 'settings.json'), {
      'auth': {'type': authMode.authType},
    });

    final warnings = <SessionHomeWarning>[];
    if (authMode == AntigravityAuthMode.official && !ctx.crossMachine) {
      // The adapter's OAuth store is file-only outside macOS, and sessions run
      // with an isolated GEMINI_HOME. Seed the TeamPilot sign-in token first,
      // then fall back to a token the user created with the adapter directly.
      final catalogPc = ctx.catalog.pathContext;
      final loginHome = catalogPc.join(
        ctx.catalog.basePath,
        'cli-login',
        'antigravity',
        _safeSegment(provider?.id ?? 'antigravity'),
        'home',
      );
      final sources = <String>[
        catalogPc.join(
          loginHome,
          '.gemini',
          'antigravity-acp',
          antigravityAcpTokenFileName,
        ),
        if (ctx.catalog.home.trim().isNotEmpty)
          catalogPc.join(
            ctx.catalog.home.trim(),
            '.gemini',
            'antigravity-acp',
            antigravityAcpTokenFileName,
          ),
      ];
      final seeded = await copyAntigravityAcpToken(
        sourceFs: ctx.catalog.fs,
        sources: sources,
        workFs: fs,
        workPathContext: pc,
        sessionHome: home,
      );
      if (!seeded) {
        warnings.add(
          const SessionHomeWarning.credentialsMissing(
            diagnosticCode: 'antigravity_acp_token_missing',
          ),
        );
      }
    }

    // The lifecycle derives `memberConfigDir` from `HOME` first. Member-scoped
    // settings live under the member tool dir, so hand the same path back when
    // the launch is member-scoped; without it a member ACP runtime would fall
    // back to the non-member `sessionToolDir` and miss these files. The ACP
    // capability still rewrites `HOME` to `<toolDir>/home` at spawn.
    final environment = <String, String>{
      ..._authEnv(provider, authMode),
      // The ACP capability copies baseEnv into the adapter spawn, so the
      // selected model reaches `agy_acp_server` even though the adapter owns
      // its own settings file.
      if (model.isNotEmpty) 'AGY_ACP_DEFAULT_MODEL': model,
      if (ctx.memberId != null && ctx.memberId!.trim().isNotEmpty)
        'HOME': toolDir,
    };
    return SessionHomeContribution(
      environment: environment,
      warnings: warnings,
    );
  }

  /// Google-account rows need nothing; API keys travel in the process env and
  /// ADC turns on the adapter's `agent-platform` path.
  Map<String, String> _authEnv(
    AppProviderConfig? provider,
    AntigravityAuthMode authMode,
  ) {
    final p = provider;
    if (p == null) return const {};
    return switch (authMode) {
      AntigravityAuthMode.official => const {},
      AntigravityAuthMode.geminiApiKey => {
        if (p.apiKey.trim().isNotEmpty) 'GEMINI_API_KEY': p.apiKey.trim(),
        if (p.baseUrl.trim().isNotEmpty)
          'GOOGLE_GEMINI_BASE_URL': p.baseUrl.trim(),
      },
      AntigravityAuthMode.adc => {
        'AGY_ADC_AUTH': 'true',
        if (_configText(p, 'project').isNotEmpty)
          'GOOGLE_CLOUD_PROJECT': _configText(p, 'project'),
        if (_configText(p, 'location').isNotEmpty)
          'GOOGLE_CLOUD_LOCATION': _configText(p, 'location'),
      },
    };
  }

  String _configText(AppProviderConfig provider, String key) =>
      provider.config[key]?.toString().trim() ?? '';

  Future<AppProviderConfig?> _resolveLaunchProvider(
    SessionHomeContext ctx,
  ) async {
    final resolver = AntigravityProviderSettingsResolver(
      catalog: _catalogFor(ctx.catalog),
    );
    final team = ctx.team;
    if (team != null) {
      return resolver.resolveForLaunch(team: team, member: ctx.member);
    }
    final fromMember = ctx.member?.provider.trim() ?? '';
    if (fromMember.isNotEmpty) {
      final provider = await resolver.findById(fromMember);
      if (provider != null) return provider;
    }
    final official = ctx.resolvedProviderId?.trim().isNotEmpty == true
        ? ctx.resolvedProviderId
        : 'antigravity';
    final byId = await resolver.findById(official);
    if (byId != null) return byId;
    return resolver.resolveSole();
  }

  String _resolveModel(SessionHomeContext ctx, AppProviderConfig? provider) {
    final fromMember = ctx.member?.model.trim() ?? '';
    if (fromMember.isNotEmpty) {
      return AntigravityModelCatalog.collapse(fromMember);
    }
    final fromPreset = ctx.preset?.model.trim() ?? '';
    if (fromPreset.isNotEmpty) {
      return AntigravityModelCatalog.collapse(fromPreset);
    }
    // No model chosen anywhere → leave settings.model untouched so the CLI's
    // own default applies.
    return AntigravityModelCatalog.collapse(
      provider?.defaultModel.trim() ?? '',
    );
  }
}

/// Merges [patch] into the JSON object at [path], keeping unknown keys. Nested
/// maps merge recursively so `auth.type` does not drop sibling `auth` keys.
/// [remove] deletes top-level keys the patch no longer owns.
Future<void> _mergeJson(
  AgentWritableFileSystem fs,
  String path,
  Map<String, Object?> patch, {
  Iterable<String> remove = const [],
}) async {
  final existingText = await fs.readString(path);
  final existing = existingText == null || existingText.trim().isEmpty
      ? <String, Object?>{}
      : (jsonDecode(existingText) as Map).cast<String, Object?>();
  final merged = _deepMerge(existing, patch);
  for (final key in remove) {
    merged.remove(key);
  }
  await fs.ensureDir(fs.pathContext.dirname(path));
  await fs.atomicWrite(
    path,
    const JsonEncoder.withIndent('  ').convert(merged),
  );
}

Map<String, Object?> _deepMerge(
  Map<String, Object?> base,
  Map<String, Object?> patch,
) {
  final out = <String, Object?>{...base};
  patch.forEach((key, value) {
    final current = out[key];
    if (current is Map && value is Map) {
      out[key] = _deepMerge(
        current.cast<String, Object?>(),
        value.cast<String, Object?>(),
      );
    } else {
      out[key] = value;
    }
  });
  return out;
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

/// Mirrors the login dialog's provider-directory sanitizer.
String _safeSegment(String id) =>
    id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
