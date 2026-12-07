import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/acp_settings.dart';
import 'capabilities/defaults.dart';
import 'capabilities/executable.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session.dart';
import 'capabilities/workspace_base_info.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'provider.dart';
import 'session_usage.dart';

final class DoubaoCliTool implements CliToolDefinition {
  const DoubaoCliTool({
    this.teamBehavior = const DoubaoTeamBehavior(),
    this.executable = const DoubaoExecutableCapability(),
    this.session = const DoubaoCliSessionCapability(),
    this.provider = const DoubaoProviderCapability(),
    this.terminalBehavior = const DoubaoTerminalBehavior(),
    this.plugin = const DoubaoPluginCapability(),
    this.chatInteraction = const DoubaoChatInteraction(),
    this.runtimeEvents = const DoubaoChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const DoubaoNativeCommands(),
    this.aiHistory = const DoubaoAiHistoryCapability(),
    this.sessionUsage = const DoubaoSessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const DoubaoPromptCapability(),
    this.mcp = const DoubaoMcpCapability(),
    this.hookWriter = const DoubaoHookWriter(),
    this.workspaceBaseInfo = const DoubaoWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.acp = const DoubaoAcpCapability(),
    this.acpSettings = const DoubaoAcpSettings(),
    this.rewindExclude = const DoubaoRewindExclude(),
  });

  final TeamBehaviorCapability teamBehavior;
  final CliExecutableCapability executable;
  final CliSessionCapability session;
  final ProviderCapability provider;
  final TerminalBehaviorCapability terminalBehavior;
  final PluginCapability plugin;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final AiHistoryCapability aiHistory;
  final DoubaoSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final AcpSettingsCapability acpSettings;
  final RewindExcludeCapability rewindExclude;

  @override
  AgentId get id => const AgentId('doubao');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    executable,
    session,
    provider,
    teamBehavior,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    skill,
    nativeCommands,
    aiHistory,
    const DoubaoAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    workspaceBaseInfo,
    launchSecurity,
    acp,
    acpSettings,
    rewindExclude,
  ];
}
