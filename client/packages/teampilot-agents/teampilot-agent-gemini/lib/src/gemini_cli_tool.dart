import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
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

/// Gemini CLI (`@google/gemini-cli`) registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.79: every capability here is exported by
/// this package, so the app only re-exports the class. Host-owned capabilities
/// that still need app types (member-config inspection and session-home
/// materialization) are attached by the app registry via `decorate`.
final class GeminiCliTool implements CliToolDefinition {
  const GeminiCliTool({
    this.teamBehavior = const GeminiTeamBehavior(),
    this.executable = const GeminiExecutableCapability(),
    this.session = const GeminiCliSessionCapability(),
    this.provider = const GeminiProviderCapability(),
    this.terminalBehavior = const GeminiTerminalBehavior(),
    this.plugin = const GeminiPluginCapability(),
    this.chatInteraction = const GeminiChatInteraction(),
    this.runtimeEvents = const GeminiChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const GeminiNativeCommands(),
    this.aiHistory = const GeminiAiHistoryCapability(),
    this.sessionUsage = const GeminiSessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const GeminiPromptCapability(),
    this.mcp = const GeminiMcpCapability(),
    this.hookWriter = const GeminiHookWriter(),
    this.workspaceBaseInfo = const GeminiWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.acp = const GeminiAcpCapability(),
    this.rewindExclude = const GeminiRewindExclude(),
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
  final GeminiSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final RewindExcludeCapability rewindExclude;

  @override
  AgentId get id => const AgentId('gemini');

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
    const GeminiAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    workspaceBaseInfo,
    launchSecurity,
    acp,
    rewindExclude,
  ];
}
