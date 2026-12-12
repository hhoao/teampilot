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
import 'hook_writer.dart';
import 'hook_support.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'session_usage.dart';
import 'managed_provider_usage.dart';

/// CodeBuddy CLI (`codebuddy`, alias `cbc`).
///
/// ACP-only: the CLI is launched as `codebuddy --acp` and never as a PTY.
/// Package-owned since Spec 11 §89.80; provider, plugin/headless, ACP settings
/// and member-config inspection stay host-side and are attached by the app.
final class CodebuddyCliTool implements CliToolDefinition {
  const CodebuddyCliTool({
    this.teamBehavior = const CodebuddyTeamBehavior(),
    this.executable = const CodebuddyExecutableCapability(),
    this.session = const CodebuddyCliSessionCapability(),
    this.terminalBehavior = const CodebuddyTerminalBehavior(),
    this.plugin = const CodebuddyPluginCapability(),
    this.chatInteraction = const CodebuddyChatInteraction(),
    this.runtimeEvents = const CodebuddyChatInteraction(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const CodebuddyNativeCommands(),
    this.aiHistory = const CodebuddyAiHistoryCapability(),
    this.sessionUsage = const CodebuddySessionUsageCapability(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.prompt = const CodebuddyPromptCapability(),
    this.mcp = const CodebuddyMcpCapability(),
    this.hookWriter = const CodebuddyHookWriter(),
    this.workspaceBaseInfo = const CodebuddyWorkspaceBaseInfo(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.acp = const CodebuddyAcpCapability(),
    this.rewindExclude = const CodebuddyRewindExclude(),
    this.managedProviderUsage = const CodebuddyManagedProviderUsageCapability(),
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
  final CodebuddySessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('codebuddy');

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
    const CodebuddyAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    const StaticHookImportCapability(
      dialect: ClaudeFamilyHooksJsonDialect(),
      hookSupport: codebuddyHookSupport,
    ),
    workspaceBaseInfo,
    launchSecurity,
    acp,
    rewindExclude,
    // `logs`/`traces` are debug output; `file-history` holds per-edit backups.
    const DeclaredSessionCleanupCapability(
      disposableLogPaths: ['logs', 'traces', 'file-history'],
    ),
    managedProviderUsage,
  ];
}
