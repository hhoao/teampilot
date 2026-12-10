import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/agent_launch.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/session.dart';
import 'capabilities/skill.dart';
import 'capabilities/mcp.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/standalone_launch.dart';
import 'capabilities/user_extra_args_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'chat_interaction.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'team_behavior.dart';
import 'terminal_behavior.dart';
import 'managed_provider_usage.dart';

/// Opencode CLI registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.80; provider/headless/MCP/skill/hook-writer/
/// plugin/ACP settings/member-config inspection stay host-side and are
/// decorated by the app.
final class OpencodeCliTool implements CliToolDefinition {
  OpencodeCliTool({
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
    this.teamBehavior = const OpencodeTeamBehavior(),
    this.standalone = const OpencodeStandaloneLaunch(),
    this.sessionSelection = const OpencodeSessionSelectionLaunch(),
    this.workspaceBaseInfo = const OpencodeWorkspaceBaseInfo(),
    this.modelLaunch = const OpencodeModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const OpencodePermissionLaunch(),
    this.agentLaunch = const OpencodeAgentLaunch(),
    this.userExtraArgs = const OpencodeUserExtraArgsLaunch(),
    this.session = const OpencodeCliSessionCapability(),
    OpencodeExecutableCapability? executable,
    this.terminalBehavior = const OpencodeTerminalBehavior(),
    this.chatInteraction = const OpencodeChatInteraction(),
    this.runtimeEvents = const OpencodeChatInteraction(),
    OpencodeAiHistoryCapability? aiHistory,
    this.sessionUsage = const OpencodeSessionUsageCapability(),
    this.skill = const OpencodeSkillCapability(),
    this.mcp = const OpencodeMcpCapability(),
    this.plugin = const OpencodePluginCapability(),
    this.nativeCommands = const OpencodeNativeCommands(),
    this.prompt = const OpencodePromptCapability(),
    this.acp = const OpencodeAcpCapability(),
    this.rewindExclude = const OpencodeRewindExclude(),
    this.managedProviderUsage = const OpencodeManagedProviderUsageCapability(),
  }) : executable =
           executable ?? OpencodeExecutableCapability(environment: environment),
       aiHistory =
           aiHistory ?? OpencodeAiHistoryCapability(environment: environment);

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final OpencodeTerminalBehavior terminalBehavior;
  final TeamBehaviorCapability teamBehavior;
  final OpencodeStandaloneLaunch standalone;
  final OpencodeSessionSelectionLaunch sessionSelection;
  final OpencodeWorkspaceBaseInfo workspaceBaseInfo;
  final OpencodeModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final OpencodePermissionLaunch permissionLaunch;
  final OpencodeAgentLaunch agentLaunch;
  final OpencodeUserExtraArgsLaunch userExtraArgs;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final OpencodeAiHistoryCapability aiHistory;
  final SessionUsageCapability sessionUsage;
  final SkillCapability skill;
  final McpCapability mcp;
  final PluginCapability plugin;
  final NativeCommandCapability nativeCommands;
  final PromptCapability prompt;
  final OpencodeAcpCapability acp;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('opencode');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    standalone,
    sessionSelection,
    workspaceBaseInfo,
    modelLaunch,
    launchSecurity,
    permissionLaunch,
    agentLaunch,
    userExtraArgs,
    executable,
    session,
    terminalBehavior,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    const OpencodeAcpToolCallMapper(),
    skill,
    sessionUsage,
    mcp,
    plugin,
    nativeCommands,
    prompt,
    acp,
    rewindExclude,
    managedProviderUsage,
  ];
}
