import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/acp_adapter_installer.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/prompt_launch.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/workspace_trust.dart';
import 'chat_interaction.dart';
import 'hook_support.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'managed_provider_usage.dart';
import 'team_behavior.dart';
import 'terminal_behavior.dart';
import 'widgets/claude_member_agent_preset_field.dart';

/// Claude Code registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.80; provider/headless/MCP/plugin and
/// member-config inspection stay host-side and are decorated by the app.
final class ClaudeCliTool implements CliToolDefinition {
  ClaudeCliTool({
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
    this.teamBehavior = const ClaudeTeamBehavior(),
    this.memberAgentPreset = const ClaudeMemberAgentPresetCapability(),
    this.sessionSelection = const ClaudeSessionSelectionLaunch(),
    this.workspaceBaseInfo = const ClaudeWorkspaceBaseInfo(),
    this.workspaceTrust = const ClaudeWorkspaceTrustCapability(),
    this.modelLaunch = const ClaudeModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const ClaudePermissionLaunch(),
    this.promptLaunch = const ClaudePromptLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.session = const ClaudeCliSessionCapability(),
    this.executable = const ClaudeExecutableCapability(),
    this.terminalBehavior = const ClaudeTerminalBehavior(),
    PluginCapability? plugin,
    this.chatInteraction = const ClaudeChatInteraction(),
    this.runtimeEvents = const ClaudeChatInteraction(),
    ClaudeAiHistoryCapability? aiHistory,
    this.sessionUsage = const ClaudeSessionUsageCapability(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const ClaudeNativeCommands(),
    this.prompt = const ClaudePromptCapability(),
    this.acp = const ClaudeAcpCapability(),
    this.acpSettings = const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: ClaudeAcpCapability.adapterName,
      adapterInstaller: ClaudeAcpAdapterInstaller(),
    ),
    this.headless,
    HookCapability? hookWriter,
    this.rewindExclude = const ClaudeRewindExclude(),
    this.managedProviderUsage = const ClaudeManagedProviderUsageCapability(),
  }) : plugin = plugin ?? ClaudePluginCapability(environment: environment),
       aiHistory =
           aiHistory ?? ClaudeAiHistoryCapability(environment: environment),
       hookWriter =
           hookWriter ?? ClaudeFamilyHookWriter(hookSupport: claudeHookSupport);

  final HookCapability hookWriter;
  final HeadlessCapability? headless;
  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final ClaudeTerminalBehavior terminalBehavior;
  final PluginCapability plugin;
  final TeamBehaviorCapability teamBehavior;
  final MemberAgentPresetCapability memberAgentPreset;
  final ClaudeSessionSelectionLaunch sessionSelection;
  final ClaudeWorkspaceBaseInfo workspaceBaseInfo;
  final WorkspaceTrustCapability workspaceTrust;
  final ClaudeModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final ClaudePermissionLaunch permissionLaunch;
  final ClaudePromptLaunch promptLaunch;
  final UserExtraArgsProvider userExtraArgs;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final ClaudeAiHistoryCapability aiHistory;
  final SessionUsageCapability sessionUsage;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final PromptCapability prompt;
  final ClaudeAcpCapability acp;
  final AcpSettingsCapability acpSettings;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    memberAgentPreset,
    sessionSelection,
    workspaceBaseInfo,
    workspaceTrust,
    modelLaunch,
    launchSecurity,
    permissionLaunch,
    promptLaunch,
    userExtraArgs,
    executable,
    session,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    const ClaudeAcpToolCallMapper(),
    sessionUsage,
    skill,
    nativeCommands,
    prompt,
    hookWriter,
    const StaticHookImportCapability(
      dialect: ClaudeFamilyHooksJsonDialect(),
      hookSupport: claudeHookSupport,
    ),
    acp,
    acpSettings,
    rewindExclude,
    // `file-history` holds per-edit backups.
    const DeclaredSessionCleanupCapability(
      disposableLogPaths: ['file-history'],
    ),
    managedProviderUsage,
    if (headless != null) headless!,
  ];
}
