import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/defaults.dart';
import 'capabilities/executable.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/headless.dart';
import 'hook_writer.dart';
import 'hook_support.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'managed_provider_usage.dart';

/// Official Grok Build CLI (`grok`), ACP-only.
///
/// PTY launching is intentionally absent: Grok always runs as an ACP agent
/// (`grok agent stdio`) with an isolated `GROK_HOME` per seat. Package-owned
/// since Spec 11 §89.80; provider/headless/session-credential/plugin/ACP
/// settings/member-config inspection stay host-side and are decorated by the app.
final class GrokCliTool implements CliToolDefinition {
  GrokCliTool({
    this.teamBehavior = const GrokTeamBehavior(),
    this.executable = const GrokExecutableCapability(),
    this.session = const GrokCliSessionCapability(),
    this.terminalBehavior = const GrokTerminalBehavior(),
    this.plugin = const GrokPluginCapability(),
    this.chatInteraction = const GrokChatInteraction(),
    this.runtimeEvents = const GrokChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const GrokNativeCommands(),
    this.aiHistory = const GrokAiHistoryCapability(),
    this.sessionUsage = const GrokSessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const GrokPromptCapability(),
    this.mcp = const GrokMcpCapability(),
    this.hookWriter = const GrokHookWriter(),
    this.workspaceBaseInfo = const GrokWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.headless = const GrokHeadlessCapability(),
    GrokAcpCapability? acp,
    this.rewindExclude = const GrokRewindExclude(),
    this.managedProviderUsage = const GrokManagedProviderUsageCapability(),
  }) : acp = acp ?? const GrokAcpCapability();

  final TeamBehaviorCapability teamBehavior;
  final CliExecutableCapability executable;
  final CliSessionCapability session;
  final TerminalBehaviorCapability terminalBehavior;
  final PluginCapability plugin;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final AiHistoryCapability aiHistory;
  final GrokSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final HeadlessCapability headless;
  final AcpCapability acp;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('grok');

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
    const GrokAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    const StaticHookImportCapability(
      dialect: ClaudeFamilyHooksJsonDialect(),
      hookSupport: grokHookSupport,
    ),
    workspaceBaseInfo,
    launchSecurity,
    headless,
    acp,
    const GrokAcpUsageLog(),
    rewindExclude,
    // `logs` is debug output.
    const DeclaredSessionCleanupCapability(disposableLogPaths: ['logs']),
    managedProviderUsage,
  ];
}
