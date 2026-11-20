import '../../../../repositories/app_provider_repository.dart';
import '../../../io/filesystem.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';
import 'dart:io';

import 'package:teampilot/models/agent_identity.dart';
import '../../../../models/app_provider_config.dart';
import '../../../../models/launch_security_policy.dart';
import '../../../../utils/logging/logger_utils.dart';
import '../../../storage/home_storage.dart';
import '../../registry/capabilities/headless_capability.dart';
import '../../registry/headless/headless_provision_support.dart';
import '../../registry/launch/cli_launch_arg_contribution.dart';
import '../../registry/launch/headless_launch_context_adapter.dart';
import '../../registry/launch/user_extra_args_provider.dart';
import '../provider/qoder_auth_store.dart';
import '../provider/qoder_provider_settings_resolver.dart';
import '../qoder_flavor.dart';

/// Qoder one-shot via `qodercli -p`.
///
/// The flavor's config-dir env key points at the one-shot temp config dir. Qoder is
/// account-only (no API key / base URL), so provisioning writes the model
/// selection to `settings.json` and seeds `.auth` from the provider store or
/// the machine login — a fresh config dir cannot authenticate on its own.
final class QoderHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const QoderHeadlessCapability({
    this.storage,
    this.providerCatalog,
    this.flavor = QoderFlavor.global,
  });

  @override
  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  final QoderFlavor flavor;

  static const credentialsMissingWarning = 'qoder_credentials_missing';

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => flavor.executableName;

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    flavor.configDirEnvKey: context.configDir,
    // Same reason as the ACP launch: keep real token counts in the transcript.
    flavor.tokenUsageEnvKey: '1',
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessRunContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    CliHeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(ctx, flavor.cli);
    yield CliLaunchArgContribution(
      key: 'qoder-headless-command',
      phase: LaunchArgPhase.command,
      args: const ['-p'],
    );
    // `--model` and settings.json are both written: the flag wins for this
    // one-shot run, and the settings keep the same provider-config path as an
    // ACP session.
    final model = ctx.model.trim();
    if (model.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'qoder-headless-model',
        phase: LaunchArgPhase.behavior,
        args: ['--model', model],
      );
    }
    yield CliLaunchArgContribution(
      key: 'qoder-headless-permission',
      phase: LaunchArgPhase.behavior,
      args: ctx.securityPolicy == LaunchSecurityPolicy.fullAccess
          ? const ['--permission-mode', 'bypass_permissions']
          : const ['--permission-mode', 'default'],
    );
    // In stdin mode the piped content is the prompt; no positional prompt.
    if (!ctx.promptViaStdin) {
      yield CliLaunchArgContribution(
        key: 'qoder-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: [ctx.prompt],
      );
    }
    if (ctx.stream) {
      yield CliLaunchArgContribution(
        key: 'qoder-headless-stream-format',
        phase: LaunchArgPhase.prompt,
        args: const ['--output-format', 'stream-json'],
      );
    } else if (ctx.expectJson) {
      yield CliLaunchArgContribution(
        key: 'qoder-headless-json-format',
        phase: LaunchArgPhase.prompt,
        args: const ['--output-format', 'json'],
      );
    }
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String? streamResultText(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map &&
          decoded['type'] == 'result' &&
          decoded['result'] is String) {
        return (decoded['result'] as String).trim();
      }
    } on FormatException {
      // Not a JSON event line.
    }
    return null;
  }

  @override
  String extractText(ProcessResult result) {
    final out = (result.stdout as String? ?? '').trim();
    if (out.isEmpty) return '';
    try {
      final decoded = jsonDecode(out);
      if (decoded is Map && decoded['result'] is String) {
        return (decoded['result'] as String).trim();
      }
    } on FormatException {
      // Plain-text mode: stdout is the message itself.
    }
    return out;
  }

  @override
  Future<HeadlessProvisionResult> provision(
    HeadlessProvisionContext ctx,
  ) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);

    final provider = await _resolveProvider(ctx);
    final settingsPath = fs.pathContext.join(ctx.configDir, 'settings.json');
    final settings = await readJsonMap(settingsPath);

    final model = _resolveModel(ctx, provider);
    if (model.isNotEmpty) settings['model'] = model;
    final configuredEffort =
        provider?.config['reasoningEffort']?.toString().trim() ?? '';
    final effort = ctx.effort.trim().isNotEmpty
        ? ctx.effort.trim()
        : configuredEffort;
    if (effort.isNotEmpty) settings['reasoningEffort'] = effort;
    final contextWindow = _positiveTokens(provider?.config['contextWindow']);
    if (contextWindow != null) settings['contextWindow'] = contextWindow;
    await writeJson(settingsPath, settings);

    // No provider bound still seeds from the machine login — the same fallback
    // ACP sessions use, so a one-shot run can authenticate without a provider
    // row.
    final providerId = (provider?.id ?? ctx.providerId).trim();
    final store = QoderAuthStore(
      fs: fs as Filesystem,
      basePath: basePath,
      pathContext: fs.pathContext,
      machineHome: home,
      namespace: flavor.authNamespace,
      useMachineFallback: flavor.allowMachineAuthFallback,
    );
    if (await store.seedSessionAuth(
      providerId: providerId,
      sessionConfigDir: ctx.configDir,
    )) {
      return const HeadlessProvisionResult();
    }
    AppLogger.instance.w(
      'qoder: headless .auth not seeded; the run will need a sign-in '
      '(provider "$providerId")',
    );
    return const HeadlessProvisionResult(
      warnings: [credentialsMissingWarning],
      credentialsReady: false,
    );
  }

  Future<AppProviderConfig?> _resolveProvider(
    HeadlessProvisionContext ctx,
  ) async {
    if (ctx.provider != null) return ctx.provider;
    final homeStorage = storage;
    if (homeStorage == null) return null;
    final resolver = QoderProviderSettingsResolver(
      catalog: AppProviderRepository(
        basePath: basePath,
        fs: fs as Filesystem,
        storage: homeStorage as HomeStorage,
      ),
      cli: flavor.cli.agentId,
    );
    final byId = await resolver.findById(ctx.providerId);
    if (byId != null) return byId;
    return resolver.resolveSole();
  }

  String _resolveModel(
    HeadlessProvisionContext ctx,
    AppProviderConfig? provider,
  ) {
    final fromCtx = ctx.model.trim();
    if (fromCtx.isNotEmpty) return fromCtx;
    // No model chosen anywhere → leave settings.model untouched so the CLI's
    // own account default applies.
    return provider?.defaultModel.trim() ?? '';
  }
}

int? _positiveTokens(Object? raw) {
  final value = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString().trim() ?? '');
  return value == null || value <= 0 ? null : value;
}
