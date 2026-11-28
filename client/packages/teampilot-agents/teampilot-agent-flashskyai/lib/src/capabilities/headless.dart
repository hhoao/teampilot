import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../provider/flashskyai_provider.dart';
import 'model_launch.dart';
import 'permission_launch.dart';
import 'session_selection_launch.dart';
import 'workspace_base_info.dart';

/// flashskyai one-shot via `-p` print mode (Claude-style CLI), plus
/// provisioning of the isolated config dir (settings + trusted workspaces)
/// and the env it needs for the run.
final class FlashskyaiHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const FlashskyaiHeadlessCapability({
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
  bool get supportsPromptStdin => false;

  @override
  String get executable => 'flashskyai';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    FlashskyaiProviderCapability.configDirEnvKey: context.configDir,
    FlashskyaiProviderCapability.sessionHomeDirEnvKey: context.configDir,
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('flashskyai'),
    );
    yield CliLaunchArgContribution(
      key: 'flashskyai-headless-command',
      phase: LaunchArgPhase.command,
      args: ['-p'],
    );
    yield* const FlashskyaiSessionSelectionLaunch().buildLaunchArgs(
      interactive,
    );
    yield* const FlashskyaiWorkspaceBaseInfo().buildLaunchArgs(interactive);
    yield* const FlashskyaiModelLaunch().buildLaunchArgs(interactive);
    yield* const FlashskyaiPermissionLaunch().buildLaunchArgs(interactive);
    yield CliLaunchArgContribution(
      key: 'flashskyai-headless-prompt',
      phase: LaunchArgPhase.prompt,
      args: [ctx.prompt],
    );
    if (ctx.stream) {
      yield CliLaunchArgContribution(
        key: 'flashskyai-headless-stream-format',
        phase: LaunchArgPhase.prompt,
        args: ['--output-format', 'stream-json', '--verbose'],
      );
    }
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String extractText(ProcessResult result) =>
      (result.stdout as String? ?? '').trim();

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
  Future<HeadlessProvisionResult> provision(
    HeadlessLaunchContext ctx,
  ) async {
    await fs.ensureDir(ctx.configDir);

    final infra = environment.profileInfrastructureOf(_homeStorage);
    final directories = <String>[
      if (ctx.workingDirectory != null &&
          ctx.workingDirectory!.trim().isNotEmpty)
        ctx.workingDirectory!.trim(),
    ];
    if (directories.isNotEmpty) {
      final metadataPath = p.join(
        ctx.configDir,
        FlashskyaiProviderCapability.metadataFileName,
      );
      final metadata = await infra.metadataWithTrustedProjects(
        metadataPath: metadataPath,
        defaultMetadata: FlashskyaiProviderCapability.defaultMetadata,
        defaultProjectConfig: FlashskyaiProviderCapability.defaultProjectConfig,
        directories: directories,
      );
      await writeJson(metadataPath, metadata);
    }

    // flashskyai is a Claude-style CLI, so reasoning effort is carried via
    // settings.json `effortLevel` (mirrors the Claude provisioner).
    final settings = <String, Object?>{};
    if (ctx.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      settings['skipDangerousModePermissionPrompt'] = true;
    }
    final effortLabel = ctx.effort.trim();
    if (effortLabel.isNotEmpty) {
      settings['effortLevel'] = effortLabel;
    }
    await writeJson(
      p.join(ctx.configDir, FlashskyaiProviderCapability.settingsFileName),
      settings,
    );

    return HeadlessProvisionResult(
      extraEnvironment: {
        FlashskyaiProviderCapability.configDirEnvKey: ctx.configDir,
        FlashskyaiProviderCapability.sessionHomeDirEnvKey: ctx.configDir,
        'LLM_CONFIG_PATH': infra.flashskyaiLlmConfigFile,
        'FLASHSKYAI_CODE_NO_FLICKER': '1',
      },
    );
  }

  AgentHomeStorage get _homeStorage =>
      storage ??
      (throw StateError(
        'FlashskyaiHeadlessCapability was constructed without AgentHomeStorage; '
        'workspace trust provisioning requires storage threaded via CliBootstrap.',
      ));
}
