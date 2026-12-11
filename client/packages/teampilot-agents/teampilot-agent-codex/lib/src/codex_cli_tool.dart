import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/acp_adapter_installer.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/session.dart';
import 'capabilities/skill.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/workspace_trust.dart';
import 'chat_interaction.dart';
import 'codex_agent_definition.dart';
import 'codex_hooks_json_dialect.dart';
import 'hook_writer.dart';
import 'hook_support.dart';
import 'native_commands.dart';
import 'native_config_sidecar.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'team_behavior.dart';
import 'terminal_behavior.dart';
import 'managed_provider_usage.dart';

/// Codex CLI registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.80; provider/headless/MCP/skill/plugin and
/// member-config inspection stay host-side and are decorated by the app.
final class CodexCliTool implements CliToolDefinition {
  CodexCliTool({
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
    this.teamBehavior = const CodexTeamBehavior(),
    this.sessionSelection = const CodexSessionSelectionLaunch(),
    this.workspaceBaseInfo = const CodexWorkspaceBaseInfo(),
    this.workspaceTrust = const CodexWorkspaceTrustCapability(),
    this.modelLaunch = const CodexModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const CodexPermissionLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.session = const CodexCliSessionCapability(),
    this.executable = const CodexExecutableCapability(),
    this.terminalBehavior = const CodexTerminalBehavior(),
    CodexPluginCapability? plugin,
    this.chatInteraction = const CodexChatInteraction(),
    this.runtimeEvents = const CodexChatInteraction(),
    CodexAiHistoryCapability? aiHistory,
    this.sessionUsage = const CodexSessionUsageCapability(),
    this.skill = const CodexSkillCapability(),
    this.nativeCommands = const CodexNativeCommands(),
    this.prompt = const CodexPromptCapability(),
    this.hookWriter = const CodexHookWriter(),
    this.acp = const CodexAcpCapability(),
    this.acpSettings = const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: CodexAcpCapability.adapterName,
      adapterInstaller: CodexAcpAdapterInstaller(),
    ),
    this.headless,
    this.rewindExclude = const CodexRewindExclude(),
    this.managedProviderUsage = const CodexManagedProviderUsageCapability(),
  }) : plugin = plugin ?? CodexPluginCapability(environment: environment),
       aiHistory =
           aiHistory ?? CodexAiHistoryCapability(environment: environment);

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final TeamBehaviorCapability teamBehavior;
  final CodexTerminalBehavior terminalBehavior;
  final PluginCapability plugin;
  final CodexSessionSelectionLaunch sessionSelection;
  final CodexWorkspaceBaseInfo workspaceBaseInfo;
  final WorkspaceTrustCapability workspaceTrust;
  final CodexModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final CodexPermissionLaunch permissionLaunch;
  final UserExtraArgsProvider userExtraArgs;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final CodexAiHistoryCapability aiHistory;
  final SessionUsageCapability sessionUsage;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final PromptCapability prompt;
  final HookCapability hookWriter;
  final CodexAcpCapability acp;
  final AcpSettingsCapability acpSettings;
  final HeadlessCapability? headless;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('codex');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    sessionSelection,
    workspaceBaseInfo,
    workspaceTrust,
    modelLaunch,
    launchSecurity,
    permissionLaunch,
    userExtraArgs,
    executable,
    session,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    const CodexAcpToolCallMapper(),
    skill,
    sessionUsage,
    nativeCommands,
    prompt,
    hookWriter,
    const CodexNativeConfigSidecar(),
    const StaticHookImportCapability(
      dialect: CodexHooksJsonDialect(),
      hookSupport: codexHookSupport,
    ),
    acp,
    acpSettings,
    codexCacheLayout,
    rewindExclude,
    // Shared-cache mirrors that are regenerated on demand; no durable state.
    const DeclaredSessionCleanupCapability(
      disposableCachePaths: [
        '.tmp/plugins',
        'plugins/cache',
        'cache/remote_plugin_catalog',
      ],
    ),
    managedProviderUsage,
    if (headless != null) headless!,
  ];
}
