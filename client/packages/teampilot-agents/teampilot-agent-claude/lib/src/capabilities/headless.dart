import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_common/teampilot_common.dart';

import '../provider/claude_official_provider.dart';
import '../provider/claude_provider.dart';
import '../provider/claude_provider_credentials_service.dart';
import '../provider/claude_provider_settings_resolver.dart';
import 'model_launch.dart';
import 'permission_launch.dart';
import 'session_selection_launch.dart';
import 'workspace_base_info.dart';

/// Claude one-shot via `claude -p`. Effort is expressed through a temp
/// `settings.json` (`effortLevel`) under `CLAUDE_CONFIG_DIR`. Provisions the
/// isolated config dir (settings.json + credentials) for the run, mirroring
/// the standalone launch path without persisting under `config-profiles/`.
final class ClaudeHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const ClaudeHeadlessCapability({
    this.storage,
    this.providerCatalog,
    this.environment = const AgentHostEnvironment.standard(),
  });

  @override
  final AgentHostEnvironment environment;

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => 'claude';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    'CLAUDE_CONFIG_DIR': context.configDir,
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('claude'),
    );
    yield CliLaunchArgContribution(
      key: 'claude-headless-command',
      phase: LaunchArgPhase.command,
      args: ['-p'],
    );
    yield* const ClaudeSessionSelectionLaunch().buildLaunchArgs(interactive);
    yield* const ClaudeWorkspaceBaseInfo().buildLaunchArgs(interactive);
    yield* const ClaudeModelLaunch().buildLaunchArgs(interactive);
    yield* const ClaudePermissionLaunch().buildLaunchArgs(interactive);
    // In stdin mode the piped content is the prompt; no positional prompt.
    if (!ctx.promptViaStdin) {
      yield CliLaunchArgContribution(
        key: 'claude-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: [ctx.prompt],
      );
    }
    if (ctx.stream) {
      yield CliLaunchArgContribution(
        key: 'claude-headless-stream-format',
        phase: LaunchArgPhase.prompt,
        args: ['--output-format', 'stream-json', '--verbose'],
      );
    } else if (ctx.expectJson) {
      yield CliLaunchArgContribution(
        key: 'claude-headless-json-format',
        phase: LaunchArgPhase.prompt,
        args: ['--output-format', 'json'],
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
    HeadlessLaunchContext ctx,
  ) async {
    final fs = this.fs;
    final basePath = this.basePath;
    await fs.ensureDir(ctx.configDir);

    final warnings = <String>[];
    final resolver = ClaudeProviderSettingsResolver(
      catalog: repository,
      generator: const ToolConfigGenerator(),
    );
    final providerSettings = await resolver.resolve(ctx.providerId);
    if (providerSettings == null) {
      return const HeadlessProvisionResult(
        warnings: ['claude_provider_missing'],
        credentialsReady: false,
      );
    }

    final settings = Map<String, Object?>.from(providerSettings);
    final env = <String, Object?>{
      ...?((settings['env'] as Map?)?.map(
        (key, value) => MapEntry(key.toString(), value),
      )),
    };
    env['CLAUDE_CODE_NO_FLICKER'] = '1';
    env.putIfAbsent('CCGUI_CLI_LOGIN_AUTHORIZED', () => '1');
    env.putIfAbsent('CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC', () => '1');
    env.remove('CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS');

    final modelLabel = ctx.model.trim();
    if (modelLabel.isNotEmpty) {
      // Pin every tier default to the selected model so the one-shot call uses
      // exactly it, regardless of which tier the CLI routes background work to.
      // `--model` is also passed by the invocation; these env vars are a
      // belt-and-braces guarantee for a single headless run (not an interactive
      // session), so the cost of pinning Haiku-tier tasks is negligible.
      env['ANTHROPIC_MODEL'] = modelLabel;
      env['ANTHROPIC_DEFAULT_HAIKU_MODEL'] = modelLabel;
      env['ANTHROPIC_DEFAULT_SONNET_MODEL'] = modelLabel;
      env['ANTHROPIC_DEFAULT_OPUS_MODEL'] = modelLabel;
    }

    settings['env'] = env;
    final effortLabel = ctx.effort.trim();
    if (effortLabel.isNotEmpty) {
      settings['effortLevel'] = effortLabel;
    }
    if (ctx.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      settings['skipDangerousModePermissionPrompt'] = true;
    }
    settings.remove('teammateMode');

    await writeJson(p.join(ctx.configDir, 'settings.json'), settings);

    final directories = <String>[
      if (ctx.workingDirectory != null &&
          ctx.workingDirectory!.trim().isNotEmpty)
        ctx.workingDirectory!.trim(),
    ];
    if (directories.isNotEmpty) {
      final metadataPath = p.join(
        ctx.configDir,
        ClaudeProviderCapability.metadataFileName,
      );
      final metadata = await environment.profileInfrastructureOf(_homeStorage)
          .metadataWithTrustedProjects(
            metadataPath: metadataPath,
            defaultMetadata: ClaudeProviderCapability.defaultMetadata,
            defaultProjectConfig: ClaudeProviderCapability.defaultProjectConfig,
            directories: directories,
          );
      await writeJson(metadataPath, metadata);
    }

    var credentialsReady = true;
    if (isOfficialClaudeSettings(providerSettings)) {
      final credentials = ClaudeProviderCredentialsService(
        storage: _homeStorage,
        fs: fs,
        basePath: basePath,
        resolveHomeDirectory: () => home,
      );
      final binding = ctx.provider == null
          ? CredentialBindingKind.linked
          : _resolveCredentialBinding(ctx.provider!);
      final link = await credentials.ensureLinked(
        ctx.configDir,
        ctx.providerId,
        binding: binding,
        homeDirectory: home,
      );
      if (link == CredentialLinkResult.missing) {
        credentialsReady = false;
        warnings.add('claude_credentials_missing');
      }
    }

    return HeadlessProvisionResult(
      warnings: warnings,
      credentialsReady: credentialsReady,
    );
  }

  AgentHomeStorage get _homeStorage =>
      storage ??
      (throw StateError(
        'ClaudeHeadlessCapability was constructed without AgentHomeStorage; '
        'credential provisioning requires storage threaded via CliBootstrap.',
      ));

  static CredentialBindingKind _resolveCredentialBinding(
    AppProviderConfig provider,
  ) {
    final raw = provider.config[credentialBindingConfigKey];
    if (raw != null) return CredentialBindingKind.parse(raw);
    return const ClaudeProviderCapability().defaultBinding(provider);
  }
}
