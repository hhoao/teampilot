import 'dart:convert';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../grok_auth_store.dart';
import '../grok_constants.dart';
import '../grok_provider_settings_resolver.dart';
import '../grok_toml.dart';

/// grok auth.json scope key (`<issuer>::<client_id>`) for the xAI OIDC login.
const _xaiAuthScopeKey =
    'https://auth.x.ai::b1a00492-073a-47ea-816f-4c329264a828';

/// Grok one-shot via `grok -p <prompt>`, plus provisioning of an isolated
/// `GROK_HOME` (config.toml model + access-token-only auth.json or
/// XAI_API_KEY).
final class GrokHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const GrokHeadlessCapability({
    this.storage,
    this.providerCatalog,
    this.authority,
    this.environment = const AgentHostEnvironment.standard(),
  });

  @override
  final AgentHostEnvironment environment;

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  /// Control-plane owner of the xAI refresh token. When present, an OAuth seat
  /// receives only a short-lived access token on disk.
  final AgentOAuthCredentialAuthority? authority;

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsPromptStdin => false;

  @override
  String get executable => GrokConstants.executableName;

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    GrokConstants.homeEnvKey: context.configDir,
    'GROK_DISABLE_AUTOUPDATER': '1',
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('grok'),
    );
    final model = ctx.model.trim();
    if (model.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-model',
        phase: LaunchArgPhase.model,
        args: ['--model', model],
      );
    }
    final effort = ctx.effort.trim();
    if (effort.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-effort',
        phase: LaunchArgPhase.behavior,
        args: ['--reasoning-effort', effort],
      );
    }
    if (ctx.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-permission',
        phase: LaunchArgPhase.behavior,
        args: ['--always-approve'],
      );
    } else {
      yield CliLaunchArgContribution(
        key: 'grok-headless-permission',
        phase: LaunchArgPhase.behavior,
        args: ['--permission-mode', 'default'],
      );
    }
    final resume = ctx.resumeSessionId?.trim() ?? '';
    if (resume.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-resume',
        phase: LaunchArgPhase.session,
        args: ['--resume', resume],
      );
    }
    if (!ctx.promptViaStdin) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: ['-p', ctx.prompt],
      );
    }
    if (ctx.stream) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-stream-format',
        phase: LaunchArgPhase.behavior,
        args: ['--output-format', 'streaming-json'],
      );
    } else if (ctx.expectJson) {
      yield CliLaunchArgContribution(
        key: 'grok-headless-json-format',
        phase: LaunchArgPhase.behavior,
        args: ['--output-format', 'json'],
      );
    }
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String? streamResultText(String line) {
    // `streaming-json` terminal `end` carries metadata, not the final text.
    // The accumulated `text` events are reconstructed by [extractText].
    return null;
  }

  @override
  String extractText(ProcessResult result) {
    final out = (result.stdout as String? ?? '').trim();
    if (out.isEmpty) return '';
    // json (single object) and streaming-json (NDJSON) both start with `{`.
    final objects = <Map<String, Object?>>[];
    if (out.startsWith('{')) {
      try {
        final decoded = jsonDecode(out);
        if (decoded is Map) {
          objects.add(Map<String, Object?>.from(decoded));
        }
      } on FormatException {
        for (final line in out.split('\n')) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('{')) continue;
          try {
            final decoded = jsonDecode(trimmed);
            if (decoded is Map) {
              objects.add(Map<String, Object?>.from(decoded));
            }
          } on FormatException {
            // Skip malformed stream lines.
          }
        }
      }
    }
    if (objects.isEmpty) return out;

    // Single-object `json`: `text` is the response. `--output-format json`
    // does not use the Messages `result` field.
    for (final object in objects) {
      final type = object['type']?.toString() ?? '';
      if (type == 'result' || type == 'end') {
        final text = object['result'] ?? object['text'];
        if (text is String && text.trim().isNotEmpty) return text.trim();
      }
    }
    final text = objects
        .where((object) => object['type']?.toString() == 'text')
        .map((object) => object['data']?.toString() ?? '')
        .join();
    if (text.trim().isNotEmpty) return text.trim();
    for (final object in objects) {
      final value = object['text'];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return out;
  }

  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);

    final provider =
        ctx.provider ??
        await GrokProviderSettingsResolver(
          catalog: repository,
        ).findById(ctx.providerId);
    final model = ctx.model.trim().isNotEmpty
        ? ctx.model.trim()
        : provider?.defaultModel.trim() ?? '';
    final configPath = fs.pathContext.join(
      ctx.configDir,
      GrokConstants.configFileName,
    );
    if (model.isNotEmpty) {
      await mergeGrokTomlSection(
        fs: fs,
        configPath: configPath,
        section: 'models',
        values: {'default': model},
      );
    }
    await writeGrokIsolationDefaults(fs, configPath);

    final extraEnvironment = <String, String>{};
    final apiKey = provider?.apiKey.trim() ?? '';
    if (apiKey.isNotEmpty) {
      extraEnvironment[GrokConstants.apiKeyEnvKey] = apiKey;
    } else {
      final providerId = provider?.id.trim() ?? ctx.providerId.trim();
      final outcome = await _leaseForHeadless(providerId);
      final lease = outcome.lease;
      if (lease == null) {
        return HeadlessProvisionResult(
          extraEnvironment: extraEnvironment,
          status: outcome.status,
        );
      }
      await _writeAccessOnlyAuth(ctx.configDir, lease);
    }

    return HeadlessProvisionResult(extraEnvironment: extraEnvironment);
  }

  /// Mints a lease for a one-shot run. On the first run after upgrading, the
  /// pre-Authority `providers/<ns>/<id>/auth.json` is migrated once so an
  /// already-signed-in install keeps working.
  Future<({CredentialLease? lease, HeadlessProvisionStatus status})>
  _leaseForHeadless(String providerId) async {
    final target = authority;
    if (target == null) {
      return (lease: null, status: HeadlessProvisionStatus.unavailable);
    }
    // A transient IdP outage / timeout keeps the refresh token on the control
    // plane. Return structured unavailability instead of letting the raw
    // exception escape. Log only the failure class — never the cause, which may
    // quote token material.
    try {
      try {
        final lease = await target.lease(
          providerId: providerId,
          sessionId: 'headless',
        );
        return (lease: lease, status: HeadlessProvisionStatus.ready);
      } on CredentialUnavailableException {
        if (!await target.importLegacyAuthJson(providerId)) {
          return (
            lease: null,
            status: HeadlessProvisionStatus.credentialsMissing,
          );
        }
        try {
          final lease = await target.lease(
            providerId: providerId,
            sessionId: 'headless',
          );
          return (lease: lease, status: HeadlessProvisionStatus.ready);
        } on CredentialUnavailableException {
          return (
            lease: null,
            status: HeadlessProvisionStatus.credentialsMissing,
          );
        }
      }
    } on CredentialTransientException catch (error) {
      environment.logger.warning(
        'GrokHeadlessCapability: credential refresh temporarily unavailable '
        'for provider $providerId (${error.cause.runtimeType})',
      );
      return (lease: null, status: HeadlessProvisionStatus.unavailable);
    }
  }

  /// An access token is all a one-shot run needs; the refresh token never
  /// leaves the control plane.
  Future<void> _writeAccessOnlyAuth(
    String configDir,
    CredentialLease lease,
  ) async {
    final path = fs.pathContext.join(configDir, GrokConstants.authFileName);
    await fs.atomicWrite(
      path,
      jsonEncode({
        _xaiAuthScopeKey: {
          'key': lease.accessToken,
          'expires_at': lease.expiresAt.toUtc().toIso8601String(),
          'auth_mode': 'Oidc',
        },
      }),
    );
    GrokAuthStore(
      fs: fs,
      basePath: basePath,
      pathContext: fs.pathContext,
      machineHome: home,
    ).restrictFile(path);
  }
}
