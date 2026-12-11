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
import 'headless.dart';
import 'hook_writer.dart';
import 'managed_provider_usage.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'session_usage.dart';

/// Antigravity CLI (`agy`) tool definition.
///
/// ACP-only: TeamPilot launches the separate Antigravity ACP adapter and never
/// launches this CLI as a PTY. Package-owned since Spec 11 §89.80; provider,
/// plugin, ACP settings and member-config inspection stay host-side and are
/// attached by the app registry.
final class AntigravityCliTool implements CliToolDefinition {
  const AntigravityCliTool({
    this.teamBehavior = const AntigravityTeamBehavior(),
    this.executable = const AntigravityExecutableCapability(),
    this.session = const AntigravityCliSessionCapability(),
    this.terminalBehavior = const AntigravityTerminalBehavior(),
    this.plugin = const AntigravityPluginCapability(),
    this.chatInteraction = const AntigravityChatInteraction(),
    this.runtimeEvents = const AntigravityChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.mcp = const AntigravityMcpCapability(),
    this.hookWriter = const AntigravityHookWriter(),
    this.nativeCommands = const AntigravityNativeCommands(),
    this.prompt = const AntigravityPromptCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.workspaceBaseInfo = const AntigravityWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.headless = const AntigravityHeadlessCapability(),
    this.acp = const AntigravityAcpCapability(),
    this.aiHistory = const AntigravityAiHistoryCapability(),
    this.sessionUsage = const AntigravitySessionUsageCapability(),
    this.rewindExclude = const AntigravityRewindExclude(),
    this.managedProviderUsage =
        const AntigravityManagedProviderUsageCapability(),
  });

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final TeamBehaviorCapability teamBehavior;
  final TerminalBehaviorCapability terminalBehavior;
  final PluginCapability plugin;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final SkillCapability skill;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final NativeCommandCapability nativeCommands;
  final PromptCapability prompt;
  final UserExtraArgsProvider userExtraArgs;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final HeadlessCapability headless;
  final AcpCapability acp;
  final AiHistoryCapability aiHistory;
  final AntigravitySessionUsageCapability sessionUsage;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('antigravity');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    executable,
    session,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    skill,
    mcp,
    hookWriter,
    nativeCommands,
    prompt,
    userExtraArgs,
    workspaceBaseInfo,
    launchSecurity,
    headless,
    acp,
    aiHistory,
    const AntigravityAcpToolCallMapper(),
    sessionUsage,
    rewindExclude,
    managedProviderUsage,
    // npm's package cache inside the CLI home; regenerated on install. home/.gemini is durable state.
    const DeclaredSessionCleanupCapability(disposableCachePaths: ['home/.npm']),
  ];
}
