import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../remote_cli_locator.dart';
import '../../../ssh/ssh_member_session.dart';
import '../../../ssh/agent_ssh_session_adapter.dart';
import '../../../../l10n/l10n_extensions.dart';
import '../../../terminal/terminal_transport_starter.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';

import '../../../../widgets/home_storage_scope.dart';
import '../../../io/filesystem.dart';
import '../../../provider/provider_catalog_access.dart';
import '../../../remote/remote_profile_context.dart';
import '../../../ssh/ssh_client_factory.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/provider_session_home.dart';
import '../../registry/config_profile/config_profile_context.dart';
import '../../../terminal/terminal_transport_starter.dart';


/// Host side of the Antigravity provider: per-session settings files under the
/// isolated `HOME`, and the `agy` login terminal (local or SSH).
final class AntigravityProviderHost
    implements ProviderSessionHomeHost, ProviderLoginHost {
  AntigravityProviderHost({required this.storage});

  /// Home control-plane storage injected at registry construction; required to
  /// read the provider catalog and to host the login terminal.
  final HomeStorage? storage;

  static const _modelProviderApiKey = 'gemini';

  @override
  Widget buildLoginDialog(
    BuildContext context, {
    required AppProviderConfig provider,
    required String executable,
  }) {
    final profile = remoteSshProfileFromContext(context);
    if (profile != null) {
      final factory = context.read<SshClientFactory>();
      final l10n = context.l10n;
      return AntigravityRemoteLoginDialog(
        provider: provider,
        executable: executable,
        profile: profile,
        openSession: (SshProfile target) async => AgentSshSessionAdapter(
          await SshMemberSession.open(factory, target),
        ),
        locateExecutable: (session) =>
            const DefaultRemoteCliLocator('agy').locate((command) async {
              final result = await session.runWithResult(command);
              return SshCommandResult(
                exitCode: result.exitCode ?? 1,
                stdout: utf8.decode(result.stdout, allowMalformed: true),
                stderr: utf8.decode(result.stderr, allowMalformed: true),
              );
            }),
        labels: AntigravityLoginLabels(
          title: l10n.antigravity.credentialsLoginTitle,
          intro: l10n.antigravity.credentialsLoginIntro,
          starting: l10n.antigravity.credentialsLoginStarting,
          failed: (error) =>
              l10n.antigravity.credentialsLoginFailed(error: error),
          exited: l10n.antigravity.credentialsLoginExited,
          verifyFailed: l10n.antigravity.credentialsLoginVerifyFailed,
          cancel: l10n.antigravity.credentialsCancel,
          done: l10n.antigravity.credentialsDone,
          retry: l10n.antigravity.credentialsRetry,
        ),
      );
    }
    final l10n = context.l10n;
    return AntigravityLoginDialog(
      provider: provider,
      executable: executable,
      storage: storage ?? homeStorageOf(context),
      starter: defaultTransportStarter,
      labels: AntigravityLoginLabels(
        title: l10n.antigravity.credentialsLoginTitle,
        intro: l10n.antigravity.credentialsLoginIntro,
        starting: l10n.antigravity.credentialsLoginStarting,
        failed: (error) =>
            l10n.antigravity.credentialsLoginFailed(error: error),
        exited: l10n.antigravity.credentialsLoginExited,
        verifyFailed: l10n.antigravity.credentialsLoginVerifyFailed,
        cancel: l10n.antigravity.credentialsCancel,
        done: l10n.antigravity.credentialsDone,
        retry: l10n.antigravity.credentialsRetry,
      ),
    );
  }

  // ---- Session-home materialization ----
  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) async {
    final paths = ctx.paths as ConfigProfileDelegate;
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
    return SessionHomeContribution(environment: environment);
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
    final home = storage;
    if (home == null) return null;
    final resolver = AntigravityProviderSettingsResolver(
      catalog: providerCatalogRepository(
        ctx.catalog as ConfigProfilePaths,
        storage: home,
      ),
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
