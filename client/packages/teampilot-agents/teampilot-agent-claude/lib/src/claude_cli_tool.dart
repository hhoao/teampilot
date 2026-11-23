import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'ai_history_capability.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/prompt_launch.dart';
import 'capabilities/plugin.dart';
import 'capabilities/session.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'chat_interaction.dart';
import 'hook_support.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'team_behavior.dart';
import 'terminal_behavior.dart';

/// Claude Code registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.80; provider/headless/MCP/plugin/ACP
/// settings/member-config inspection stay host-side and are decorated by the app.
final class ClaudeCliTool implements CliToolDefinition {
  ClaudeCliTool({
    this.teamBehavior = const ClaudeTeamBehavior(),
    this.sessionSelection = const ClaudeSessionSelectionLaunch(),
    this.workspaceBaseInfo = const ClaudeWorkspaceBaseInfo(),
    this.modelLaunch = const ClaudeModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const ClaudePermissionLaunch(),
    this.promptLaunch = const ClaudePromptLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.session = const ClaudeCliSessionCapability(),
    this.executable = const ClaudeExecutableCapability(),
    this.terminalBehavior = const ClaudeTerminalBehavior(),
    this.plugin = const ClaudePluginCapability(),
    this.chatInteraction = const ClaudeChatInteraction(),
    this.runtimeEvents = const ClaudeChatInteraction(),
    this.aiHistory = const ClaudeAiHistoryCapability(),
    this.sessionUsage = const ClaudeSessionUsageCapability(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const ClaudeNativeCommands(),
    this.prompt = const ClaudePromptCapability(),
    this.acp = const ClaudeAcpCapability(),
    this.transport = const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
    this.headless,
    HookCapability? hookWriter,
  }) : hookWriter =
           hookWriter ?? ClaudeFamilyHookWriter(hookSupport: claudeHookSupport);

  final HookCapability hookWriter;
  final HeadlessCapability? headless;
  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final ClaudeTerminalBehavior terminalBehavior;
  final PluginCapability plugin;
  final TeamBehaviorCapability teamBehavior;
  final ClaudeSessionSelectionLaunch sessionSelection;
  final ClaudeWorkspaceBaseInfo workspaceBaseInfo;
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
  final CliTransportCapability transport;

  @override
  AgentIdentityRef get id => const AgentId('claude');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    sessionSelection,
    workspaceBaseInfo,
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
    sessionUsage,
    skill,
    nativeCommands,
    prompt,
    hookWriter,
    acp,
    if (headless != null) headless!,
    transport,
  ];
}
