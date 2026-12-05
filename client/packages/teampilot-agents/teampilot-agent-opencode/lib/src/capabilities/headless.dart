import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:path/path.dart' as p;

import '../opencode_config.dart';
import '../provider/opencode_credential_kind.dart';
import '../provider/opencode_credential_materializer.dart';
import '../provider/opencode_model_namespace.dart';
import '../provider/opencode_provider.dart';
import '../provider/opencode_provider_settings_resolver.dart';
import 'agent_launch.dart';
import 'model_launch.dart';
import 'session_selection_launch.dart';
import 'standalone_launch.dart';

/// opencode one-shot via `opencode run`, plus provisioning of an isolated
/// config dir (opencode.json + auth env).
final class OpencodeHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const OpencodeHeadlessCapability({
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
  bool get supportsStreaming => false;

  @override
  bool get supportsPromptStdin => false;

  @override
  String get executable => 'opencode';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    'OPENCODE_CONFIG_DIR': context.configDir,
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('opencode'),
    );
    yield* const OpencodeStandaloneLaunch().buildLaunchArgs(interactive);
    yield CliLaunchArgContribution(
      key: 'opencode-headless-command',
      phase: LaunchArgPhase.command,
      args: ['run'],
    );
    yield* const OpencodeSessionSelectionLaunch().buildLaunchArgs(interactive);
    yield* const OpencodeModelLaunch().buildHeadlessLaunchArgs(interactive);
    yield* const OpencodeAgentLaunch().buildHeadlessLaunchArgs(interactive);
    yield CliLaunchArgContribution(
      key: 'opencode-headless-prompt',
      phase: LaunchArgPhase.prompt,
      args: [ctx.prompt],
    );
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String extractText(ProcessResult result) =>
      (result.stdout as String? ?? '').trim();

  @override
  String? streamResultText(String line) => null;

  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);

    final resolved =
        ctx.provider ??
        await OpencodeProviderSettingsResolver(
          catalog: repository,
        ).findById(ctx.providerId);
    if (resolved == null) {
      return const HeadlessProvisionResult(
        status: HeadlessProvisionStatus.providerMissing,
      );
    }

    final configPath = p.join(
      ctx.configDir,
      OpencodeProviderCapability.opencodeConfigFileName,
    );
    var config = await readJsonMap(configPath);
    config = mergeOpencodeProvider(config, resolved);
    config = mergeOpencodeDefaultModel(
      config,
      providerId: OpencodeModelNamespace.forModel(
        provider: resolved,
        modelId: ctx.model,
      ),
      modelId: ctx.model,
    );
    config = mergeOpencodeSecurityPolicy(config, ctx.securityPolicy);
    final contextWindow = resolveModelContextWindow(
      resolved,
      model: ctx.model,
      entryId: ctx.model,
    );
    if (contextWindow != null) {
      config = mergeOpencodeContextWindow(
        config,
        resolved,
        contextWindow,
        memberModel: ctx.model,
        providerId: OpencodeModelNamespace.forModel(
          provider: resolved,
          modelId: ctx.model,
        ),
      );
    }
    final dialect = ctx.dialect;
    final needsSpelling =
        dialect == PathDialect.wsl || dialect == PathDialect.msys;
    final externalDirectories = <String>[
      for (final directory in ctx.additionalDirectories)
        if (directory.trim().isNotEmpty)
          needsSpelling
              // Directories are workspace members on the host's Windows plane.
              ? spellPathForProcess(
                  directory.trim(),
                  addressing: PathAddressing.windows,
                  dialect: dialect,
                )
              : directory.trim(),
    ];
    if (externalDirectories.isNotEmpty) {
      config = mergeOpencodeExternalDirectories(config, externalDirectories);
    }
    await writeJson(configPath, config);

    final extraEnvironment = <String, String>{};
    final authContent = OpencodeCredentialMaterializer.authJsonContent(
      resolved,
    );
    if (authContent != null) {
      extraEnvironment[OpencodeProviderCapability.authContentEnv] = authContent;
    } else if (OpencodeCredentialKindResolver.needsCredential(resolved)) {
      return const HeadlessProvisionResult(
        status: HeadlessProvisionStatus.credentialsMissing,
      );
    }

    return HeadlessProvisionResult(extraEnvironment: extraEnvironment);
  }
}
