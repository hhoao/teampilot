import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/defaults.dart';
import 'capabilities/executable.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'session_usage.dart';

/// GitHub Copilot CLI.
///
/// ACP-only: the CLI is launched as `copilot --acp --stdio` and never as a PTY.
/// Provider, ACP settings, and member-config inspection stay host-side.
final class CopilotCliTool implements CliToolDefinition {
  const CopilotCliTool({
    this.teamBehavior = const CopilotTeamBehavior(),
    this.executable = const CopilotExecutableCapability(),
    this.session = const CopilotCliSessionCapability(),
    this.terminalBehavior = const CopilotTerminalBehavior(),
    this.plugin = const CopilotPluginCapability(),
    this.chatInteraction = const CopilotChatInteraction(),
    this.runtimeEvents = const CopilotChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const CopilotNativeCommands(),
    this.aiHistory = const CopilotAiHistoryCapability(),
    this.sessionUsage = const CopilotSessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const CopilotPromptCapability(),
    this.mcp = const CopilotMcpCapability(),
    this.hookWriter = const CopilotHookWriter(),
    this.workspaceBaseInfo = const CopilotWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.acp = const CopilotAcpCapability(),
    this.usageLog = const CopilotAcpUsageLog(),
    this.rewindExclude = const CopilotRewindExclude(),
  });

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final TeamBehaviorCapability teamBehavior;
  final TerminalBehaviorCapability terminalBehavior;
  final PluginCapability plugin;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final AiHistoryCapability aiHistory;
  final CopilotSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final CopilotAcpUsageLog usageLog;
  final RewindExcludeCapability rewindExclude;

  @override
  AgentId get id => const AgentId('copilot');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    executable,
    session,
    teamBehavior,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    skill,
    nativeCommands,
    aiHistory,
    const CopilotAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    workspaceBaseInfo,
    launchSecurity,
    acp,
    usageLog,
    rewindExclude,
  ];
}
