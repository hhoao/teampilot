import '../../../repositories/app_provider_repository.dart';
import '../../storage/home_storage.dart';
import 'package:teampilot_common/agent_id.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

import '../../../services/cli/claude/claude_bootstrap_entry.dart';
import '../../../services/cli/claude/capabilities/acp.dart';
import '../../../services/cli/claude/capabilities/acp_adapter_installer.dart';
import '../../../services/cli/claude/capabilities/headless.dart';
import '../../../services/cli/claude/capabilities/plugin.dart';
import '../../../services/cli/codex/codex_bootstrap_entry.dart';
import '../../../services/cli/codex/capabilities/acp.dart';
import '../../../services/cli/codex/capabilities/acp_adapter_installer.dart';
import '../../../services/cli/codex/capabilities/headless.dart';
import '../../../services/cli/codex/capabilities/mcp.dart';
import '../../../services/cli/codex/capabilities/plugin.dart';
import '../../../services/cli/codex/capabilities/skill.dart';
import '../../../services/cli/codex/provider/codex_models_service.dart';
import '../../../services/cli/cursor/cursor_bootstrap_entry.dart';
import '../../../services/cli/flashskyai/capabilities/headless.dart';
import '../../../services/cli/flashskyai/capabilities/plugin.dart';
import '../../../services/cli/flashskyai/capabilities/provider.dart';
import '../claude/capabilities/mcp.dart';
import '../../../services/cli/gemini/gemini_bootstrap_entry.dart';
import '../../../services/cli/opencode/capabilities/headless.dart';
import '../../../services/cli/opencode/capabilities/mcp.dart';
import '../../../services/cli/opencode/capabilities/opencode_hook_writer.dart';
import '../../../services/cli/opencode/capabilities/plugin.dart';
import '../../../services/cli/opencode/capabilities/skill.dart';
import '../../../services/cli/opencode/opencode_bootstrap_entry.dart';
import 'capabilities/acp_settings_capability.dart';
import 'capabilities/member_config_inspection_capability.dart';
import 'capabilities/acp_capability.dart';
import 'capabilities/cli_transport_capability.dart';
import '../../../services/cli/claude/capabilities/provider.dart';
import '../../../services/cli/codex/capabilities/provider.dart';
import '../../../services/cli/cursor/capabilities/provider.dart';
import '../../../services/cli/cursor/capabilities/plugin.dart';
import '../../../services/cli/cursor/capabilities/session_lifecycle.dart';
import '../../../services/cli/cursor/capabilities/skill.dart';
import '../../../services/cli/cursor/capabilities/terminal_behavior.dart';
import '../../../services/cli/cursor/capabilities/headless.dart';
import '../../../services/cli/opencode/capabilities/provider.dart';
import 'capabilities/provider_capability.dart';
import 'capabilities/cli_session_capability.dart';
import 'capabilities/team_behavior_capability.dart';
import 'capabilities/cli_executable_capability.dart';
import 'capabilities/chat_interaction_capability.dart';
import 'capabilities/runtime_event_capability.dart';
import 'capabilities/terminal_behavior_capability.dart';
import 'capabilities/plugin_capability.dart';
import 'capabilities/workspace_base_info_capability.dart';
import 'cli_bootstrap.dart';
import 'cli_capability.dart';
import 'cli_tool_registry.dart';
import '../antigravity/antigravity_bootstrap_entry.dart';
import '../antigravity/antigravity_tool.dart';
import '../antigravity/capabilities/acp_settings.dart';
import '../antigravity/capabilities/plugin.dart';
import '../antigravity/capabilities/provider.dart';
import '../antigravity/provider/antigravity_models_service.dart';
import '../claude/claude_tool.dart';
import '../codebuddy/codebuddy_tool.dart';
import '../codebuddy/capabilities/headless.dart';
import '../codebuddy/capabilities/plugin.dart';
import '../codebuddy/capabilities/provider.dart';
import '../codebuddy/provider/codebuddy_models_service.dart';
import '../codex/codex_tool.dart';
import '../cursor/cursor_tool.dart';
import '../flashskyai/flashskyai_tool.dart';
import '../gemini/capabilities/acp.dart';
import '../gemini/capabilities/provider_session_home.dart';
import '../gemini/gemini_tool.dart';
import '../grok/capabilities/acp.dart';
import '../grok/capabilities/headless.dart';
import '../grok/capabilities/plugin.dart';
import '../grok/capabilities/provider.dart';
import '../grok/grok_bootstrap_entry.dart';
import '../grok/grok_tool.dart';
import '../opencode/opencode_tool.dart';
import '../qoder/capabilities/headless.dart';
import '../qoder/capabilities/plugin.dart';
import '../qoder/capabilities/provider.dart';
import '../qoder/provider/qoder_models_service.dart';
import '../qoder/qoder_flavor.dart';
import '../qoder/qoder_tool.dart';

void registerBuiltInCliTools(
  CliToolRegistry registry, {
  CliBootstrap? bootstrap,
}) {
  final claudeEntry = bootstrap?.entry<ClaudeBootstrapEntry>(
    const AgentId('claude'),
  );
  final codexEntry = bootstrap?.entry<CodexBootstrapEntry>(
    const AgentId('codex'),
  );
  final opencodeEntry = bootstrap?.entry<OpencodeBootstrapEntry>(
    const AgentId('opencode'),
  );
  final cursorEntry = bootstrap?.entry<CursorBootstrapEntry>(
    const AgentId('cursor'),
  );
  final geminiEntry = bootstrap?.entry<GeminiBootstrapEntry>(
    const AgentId('gemini'),
  );
  final grokEntry = bootstrap?.entry<GrokBootstrapEntry>(const AgentId('grok'));
  final storage = bootstrap?.storage;
  // Transitional: capability constructors still take the app HomeStorage
  // (credential host runners need its RuntimeContext). Production and tests
  // always pass one; a port-only bootstrap keeps the pre-configure defaults.
  final homeStorage = storage is HomeStorage ? storage : null;
  final catalog = homeStorage == null
      ? null
      : AppProviderRepository(
          basePath: homeStorage.paths.basePath,
          fs: homeStorage.fs,
          storage: homeStorage,
        );

  registry.register(
    ClaudeCliTool(
      // Auth is resolved lazily from buildEnvironment, not at construction.
      acp: ClaudeAcpCapability(
        authSource: claudeEntry?.acpAuthSource,
        locateAdapter: (_) => locateClaudeAcpAdapter(),
      ),
      headless: ClaudeHeadlessCapability(storage: homeStorage),
    ),
  );
  registry.decorate(const AgentId('claude'), [
    ClaudeProviderCapability(
      modelsService: claudeEntry?.modelsService,
      credentials: claudeEntry?.credentialsService,
      storage: homeStorage,
    ),
    const DefaultMemberConfigInspection(),
    const ClaudePluginCapability(),
    const ClaudeMcpCapability(),
    const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: ClaudeAcpCapability.adapterName,
      adapterInstaller: ClaudeAcpAdapterInstaller(),
    ),
  ]);
  registry.register(
    CodexCliTool(
      acp: CodexAcpCapability(
        authSource: codexEntry?.acpAuthSource,
        locateAdapter: (_) => locateCodexAcpAdapter(),
        codexPathSource: codexEntry?.codexPathSource,
      ),
    ),
  );
  registry.decorate(const AgentId('codex'), [
    CodexProviderCapability(
      modelsService: codexEntry?.modelsService,
      credentials: codexEntry?.credentialsService,
      cliModelsService: homeStorage == null
          ? null
          : CodexModelsService(storage: homeStorage),
      storage: homeStorage,
    ),
    CodexHeadlessCapability(
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const DefaultMemberConfigInspection(),
    const CodexPluginCapability(),
    const CodexMcpCapability(),
    const CodexSkillCapability(),
    const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: CodexAcpCapability.adapterName,
      adapterInstaller: CodexAcpAdapterInstaller(),
    ),
  ]);
  registry.register(OpencodeCliTool());
  registry.decorate(const AgentId('opencode'), [
    OpencodeProviderCapability(
      modelsService: opencodeEntry?.modelsService,
      storage: homeStorage,
    ),
    OpencodeHeadlessCapability(
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const OpencodeMcpCapability(),
    const OpencodeSkillCapability(),
    const OpencodeHookWriter(),
    const OpencodePluginCapability(),
    const DefaultMemberConfigInspection(),
    const DefaultAcpSettingsCapability(),
  ]);
  registry.register(CursorCliTool());
  registry.decorate(const AgentId('cursor'), [
    CursorProviderCapability(
      modelsService: cursorEntry?.agentModelsService,
      credentials: cursorEntry?.credentialsService,
      storage: homeStorage,
    ),
    CursorSessionLifecycleCapability(storage: homeStorage),
    CursorHeadlessCapability(
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const CursorTerminalBehavior(),
    const DefaultMemberConfigInspection(),
    const CursorPluginCapability(),
    const CursorSkillCapability(),
    const DefaultAcpSettingsCapability(),
  ]);

  registry.register(const FlashskyaiCliTool());
  registry.decorate(const AgentId('flashskyai'), [
    FlashskyaiProviderCapability(storage: homeStorage),
    FlashskyaiHeadlessCapability(storage: homeStorage),
    const DefaultMemberConfigInspection(),
    const FlashskyaiPluginCapability(),
    const FlashskyaiMcpCapability(),
  ]);

  registry.register(
    GeminiCliTool(
      // Non-const when a bootstrap entry supplies the credential source;
      // the pre-configure default omits GEMINI_API_KEY from the agent env.
      acp: GeminiAcpCapability(credentialSource: geminiEntry?.credentialSource),
    ),
  );
  // The package tool owns everything whose closure is in the gemini package.
  // These two still need host types (app member-config model, session-home
  // contract), so the host attaches them to the same registry entry.
  registry.decorate(const AgentId('gemini'), const [
    DefaultMemberConfigInspection(),
    GeminiSessionHomeMaterializer(),
  ]);

  registry.register(
    GrokCliTool(
      acp: GrokAcpCapability(credentialSource: grokEntry?.credentialSource),
    ),
  );
  // Real runtime assembly injects the control-plane adapter; the pre-configure
  // registry (launch-arg assembly only) has none. Keep it a first-class
  // capability so `auth_required` recovery can find it.
  final grokSessionCredential = grokEntry?.adapter;
  registry.decorate(const AgentId('grok'), [
    GrokProviderCapability(
      storage: homeStorage,
      fallbackCredentialSource: grokEntry?.credentialSource,
      authority: grokEntry?.authority,
      adapter: grokEntry?.adapter,
    ),
    GrokHeadlessCapability(
      storage: homeStorage,
      authority: grokEntry?.authority,
    ),
    const DefaultMemberConfigInspection(),
    const GrokPluginCapability(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
    if (grokSessionCredential != null) grokSessionCredential,
  ]);

  registry.register(const CodebuddyCliTool());
  registry.decorate(const AgentId('codebuddy'), [
    CodebuddyProviderCapability(
      storage: homeStorage,
      modelsService: homeStorage == null
          ? null
          : CodebuddyModelsService(storage: homeStorage),
    ),
    CodebuddyHeadlessCapability(storage: homeStorage),
    const DefaultMemberConfigInspection(),
    const CodebuddyPluginCapability(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);

  final antigravityEntry = bootstrap?.entry<AntigravityBootstrapEntry>(
    const AgentId('antigravity'),
  );
  registry.register(const AntigravityCliTool());
  registry.decorate(const AgentId('antigravity'), [
    AntigravityProviderCapability(
      storage: homeStorage,
      modelsService: homeStorage == null
          ? null
          : AntigravityModelsService(storage: homeStorage),
    ),
    AntigravityAcpSettings(installer: antigravityEntry?.acpInstaller),
    const DefaultMemberConfigInspection(),
    const AntigravityPluginCapability(),
  ]);
  registry.register(QoderCliTool(flavor: QoderFlavor.global));
  registry.decorate(const AgentId('qoder'), [
    QoderProviderCapability(
      flavor: QoderFlavor.global,
      storage: homeStorage,
      modelsService: homeStorage == null
          ? null
          : QoderModelsService(
              storage: homeStorage,
              namespace: QoderFlavor.global.authNamespace,
              executable: QoderFlavor.global.executableName,
              configDirEnvKey: QoderFlavor.global.configDirEnvKey,
              useMachineAuthFallback:
                  QoderFlavor.global.allowMachineAuthFallback,
            ),
    ),
    QoderHeadlessCapability(
      flavor: QoderFlavor.global,
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const DefaultMemberConfigInspection(),
    const QoderPluginCapability(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);
  registry.register(QoderCliTool(flavor: QoderFlavor.cn));
  registry.decorate(const AgentId('qoder-cn'), [
    QoderProviderCapability(
      flavor: QoderFlavor.cn,
      storage: homeStorage,
      modelsService: homeStorage == null
          ? null
          : QoderModelsService(
              storage: homeStorage,
              namespace: QoderFlavor.cn.authNamespace,
              executable: QoderFlavor.cn.executableName,
              configDirEnvKey: QoderFlavor.cn.configDirEnvKey,
              useMachineAuthFallback: QoderFlavor.cn.allowMachineAuthFallback,
            ),
    ),
    QoderHeadlessCapability(
      flavor: QoderFlavor.cn,
      storage: homeStorage,
      providerCatalog: catalog,
    ),
    const DefaultMemberConfigInspection(),
    const QoderPluginCapability(),
    const DefaultAcpSettingsCapability(usesSeparateAdapter: false),
  ]);

  assert(
    builtInAgentIds.every((cli) => registry.tryGet(cli) != null),
    'Every AgentIdentityRef must have a registered definition',
  );
  assert(
    registry.all.length == builtInAgentIds.length,
    'Registry must not contain extra definitions beyond builtInAgentIds',
  );
  assert(
    builtInAgentIds.every(
      (cli) => registry.capability<ProviderCapability>(cli) != null,
    ),
    'Every AgentIdentityRef must register ProviderCapability',
  );
  assert(
    builtInAgentIds.every(
      (cli) =>
          registry.capability<MemberConfigInspectionCapability>(cli) != null,
    ),
    'Every AgentIdentityRef must register MemberConfigInspectionCapability',
  );
  _verifyRequired<CliSessionCapability>(registry);
  _verifyRequired<TeamBehaviorCapability>(registry);
  _verifyRequired<CliExecutableCapability>(registry);
  _verifyRequired<TerminalBehaviorCapability>(registry);
  _verifyRequired<PluginCapability>(registry);
  _verifyRequired<ChatInteractionCapability>(registry);
  _verifyRequired<RuntimeEventCapability>(registry);
  _verifyRequired<WorkspaceBaseInfoCapability>(registry);
  _verifyRequired<CliTransportCapability>(registry);
  assert(
    builtInAgentIds.every((cli) {
      final transport = registry.capability<CliTransportCapability>(cli);
      return transport != null &&
          transport.supports(CliTransport.acp) ==
              (registry.capability<AcpCapability>(cli) != null);
    }),
    'CliTransportCapability ACP membership must match AcpCapability',
  );
  _verifyNativeTeamRegistration(registry);
  _verifyMemberAgentPresetRegistration(registry);
}

void _verifyRequired<T extends CliCapability>(CliToolRegistry registry) {
  assert(
    builtInAgentIds.every((cli) => registry.capability<T>(cli) != null),
    'Every AgentIdentityRef must register ${T.toString()}',
  );
}

void _verifyMemberAgentPresetRegistration(CliToolRegistry registry) {
  const allowed = {'claude', 'flashskyai'};
  final presetIds = {
    for (final def in registry.all.where(
      (d) => registry.memberAgentPresetStyle(d.id) != null,
    ))
      def.id.value,
  };
  if (presetIds.length != allowed.length ||
      !allowed.every(presetIds.contains)) {
    throw StateError(
      'Member agent preset is limited to CLIs exposing an agent preset '
      'style via TeamBehaviorCapability; '
      'got ${presetIds.join(', ')}',
    );
  }
}

void _verifyNativeTeamRegistration(CliToolRegistry registry) {
  const allowed = {'claude', 'flashskyai'};
  final nativeIds = {
    for (final def in registry.nativeTeamLaunchable) def.id.value,
  };
  if (nativeIds.length != allowed.length ||
      !allowed.every(nativeIds.contains)) {
    throw StateError(
      'Native team mode is limited to CLIs exposing native team support via '
      'TeamBehaviorCapability; '
      'got ${nativeIds.join(', ')}',
    );
  }
}
