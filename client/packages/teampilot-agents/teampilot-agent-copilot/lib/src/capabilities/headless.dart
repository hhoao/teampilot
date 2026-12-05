import 'dart:io';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import '../provider/copilot_settings.dart';

/// One-shot Copilot via `copilot -p`.
///
/// `COPILOT_HOME` points at the temp config dir. Model and effort are written
/// to `settings.json` and also passed as flags. Full access passes
/// `--allow-all`, which is the CLI's non-interactive form of `/allow-all`.
final class CopilotHeadlessCapability
    with AgentHeadlessProvisionSupport
    implements HeadlessCapability {
  const CopilotHeadlessCapability({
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

  static const homeEnvKey = 'COPILOT_HOME';

  @override
  bool get isSupported => true;

  @override
  bool get supportsStreaming => false;

  @override
  bool get supportsPromptStdin => true;

  @override
  String get executable => 'copilot';

  @override
  Map<String, String> buildEnvironment(HeadlessLaunchContext context) => {
    homeEnvKey: context.configDir,
    'COPILOT_HOOK_ALLOW_LOCALHOST': '1',
  };

  @override
  List<HeadlessConfigFile> configFiles(HeadlessLaunchContext ctx) => const [];

  @override
  Iterable<CliLaunchArgContribution> buildHeadlessLaunchArgs(
    HeadlessLaunchContext ctx,
  ) sync* {
    final interactive = interactiveContextForHeadless(
      ctx,
      const AgentId('copilot'),
    );
    yield CliLaunchArgContribution(
      key: 'copilot-headless-command',
      phase: LaunchArgPhase.command,
      args: ['-p'],
    );
    final model = copilotLaunchModel(model: ctx.model, provider: ctx.provider);
    if (model.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-model',
        phase: LaunchArgPhase.behavior,
        args: ['--model', model],
      );
    }
    final effort = copilotEffort(ctx.effort);
    if (effort.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-effort',
        phase: LaunchArgPhase.behavior,
        args: ['--effort', effort],
      );
    }
    if (ctx.securityPolicy == LaunchSecurityPolicy.fullAccess) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-permission',
        phase: LaunchArgPhase.behavior,
        args: ['--allow-all'],
      );
    }
    if (!ctx.promptViaStdin && ctx.prompt.isNotEmpty) {
      yield CliLaunchArgContribution(
        key: 'copilot-headless-prompt',
        phase: LaunchArgPhase.prompt,
        args: [ctx.prompt],
      );
    }
    yield* const UserExtraArgsProvider().buildLaunchArgs(interactive);
  }

  @override
  String? streamResultText(String line) => null;

  @override
  String extractText(ProcessResult result) =>
      (result.stdout as String? ?? '').trim();

  @override
  Future<HeadlessProvisionResult> provision(HeadlessLaunchContext ctx) async {
    final fs = this.fs;
    await fs.ensureDir(ctx.configDir);
    final model = copilotLaunchModel(model: ctx.model, provider: ctx.provider);
    final settingsPath = fs.pathContext.join(ctx.configDir, 'settings.json');
    await writeJson(
      settingsPath,
      mergeCopilotSettings(
        await readJsonMap(settingsPath),
        copilotSettingsDocument(model: model, effort: ctx.effort),
      ),
    );
    final provider = ctx.provider;
    final byok = provider == null ? null : copilotByokDocument(provider);
    final extra = <String, String>{};
    final providersPath = fs.pathContext.join(ctx.configDir, 'providers.json');
    await writeJson(providersPath, byok ?? copilotDisabledProvidersDocument);
    if (byok != null) extra['COPILOT_PROVIDERS_CONFIG'] = providersPath;
    if (model.isNotEmpty) extra['COPILOT_MODEL'] = model;
    return HeadlessProvisionResult(extraEnvironment: extra);
  }
}
