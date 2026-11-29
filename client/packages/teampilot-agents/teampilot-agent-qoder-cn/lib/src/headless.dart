import 'dart:convert';
import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'acp.dart';
import 'execution_host_services.dart';

final class QoderCnHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const QoderCnHeadlessCapability({
    this.storage,
    this.providerCatalog,
    this.seedSessionAuth,
    this.environment = const AgentHostEnvironment.standard(),
  });

  @override
  final AgentHostEnvironment environment;

  @override
  final AgentHomeStorage? storage;

  @override
  final AppProviderCatalog? providerCatalog;

  final QoderCnSeedSessionAuth? seedSessionAuth;

  static const configDirEnvKey = QoderCnAcpCapability.configDirEnvKey;
  static const tokenUsageEnvKey = QoderCnAcpCapability.tokenUsageEnvKey;

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => 'qoderclicn';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    configDirEnvKey: context.configDir,
    tokenUsageEnvKey: '1',
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('qoder-cn'),
    );
    yield CliLaunchArgContribution(
      key: 'qoder-cn-headless-command',
      phase: LaunchArgPhase.command,
      args: const ['-p'],
    );
    final model = ctx.model.trim();
    if (model.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'qoder-cn-headless-model',
        phase: LaunchArgPhase.behavior,
        args: ['--model', model],
      );
    }
    yield CliLaunchArgContribution(
      key: 'qoder-cn-headless-permission',
      phase: LaunchArgPhase.behavior,
      args: ctx.securityPolicy == LaunchSecurityPolicy.fullAccess
          ? const ['--permission-mode', 'bypass_permissions']
          : const ['--permission-mode', 'default'],
    );
    if (!ctx.promptViaStdin) {
      yield CliLaunchArgContribution(
        key: 'qoder-cn-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: [ctx.prompt],
      );
    }
    if (ctx.stream) {
      yield CliLaunchArgContribution(
        key: 'qoder-cn-headless-stream-format',
        phase: LaunchArgPhase.prompt,
        args: const ['--output-format', 'stream-json'],
      );
    } else if (ctx.expectJson) {
      yield CliLaunchArgContribution(
        key: 'qoder-cn-headless-json-format',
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
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);
    final provider = ctx.provider;
    final settingsPath = fs.pathContext.join(ctx.configDir, 'settings.json');
    final settings = await readJsonMap(settingsPath);
    final model = ctx.model.trim().isNotEmpty
        ? ctx.model.trim()
        : provider?.defaultModel.trim() ?? '';
    if (model.isNotEmpty) settings['model'] = model;
    final effort = ctx.effort.trim().isNotEmpty
        ? ctx.effort.trim()
        : provider?.config['reasoningEffort']?.toString().trim() ?? '';
    if (effort.isNotEmpty) settings['reasoningEffort'] = effort;
    await writeJson(settingsPath, settings);

    final seed = seedSessionAuth;
    if (seed == null) {
      return const HeadlessProvisionResult(
        status: HeadlessProvisionStatus.unavailable,
      );
    }
    final providerId = (provider?.id ?? ctx.providerId).trim();
    if (!await seed(providerId: providerId, sessionConfigDir: ctx.configDir)) {
      return const HeadlessProvisionResult(
        status: HeadlessProvisionStatus.credentialsMissing,
      );
    }
    return const HeadlessProvisionResult();
  }
}
