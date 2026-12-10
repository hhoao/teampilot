import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/skill.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/session_cleanup.dart';
import 'capabilities/workspace_trust.dart';
import 'chat_interaction.dart';
import 'cursor_hooks_json_dialect.dart';
import 'hook_writer.dart';
import 'hook_support.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'team_behavior.dart';
import 'managed_provider_usage.dart';

/// Cursor CLI (`cursor-agent`). Standalone and mixed-mode (HOME isolation +
/// provider auth) embedded terminal.
///
/// Package-owned since Spec 11 §89.80; provider, session lifecycle, terminal
/// behavior, skill/plugin/headless and ACP settings stay host-side and are
/// decorated by the app.
final class CursorCliTool implements CliToolDefinition {
  CursorCliTool({
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
    this.teamBehavior = const CursorTeamBehavior(),
    this.sessionSelection = const CursorSessionSelectionLaunch(),
    this.workspaceBaseInfo = const CursorWorkspaceBaseInfo(),
    this.workspaceTrust = const CursorWorkspaceTrustCapability(),
    this.sessionCleanup = const CursorSessionCleanupCapability(),
    this.modelLaunch = const CursorModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const CursorPermissionLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.executable = const CursorExecutableCapability(),
    this.mcp = const CursorMcpCapability(),
    CursorPluginCapability? plugin,
    this.chatInteraction = const CursorChatInteraction(),
    this.runtimeEvents = const CursorChatInteraction(),
    CursorAiHistoryCapability? aiHistory,
    this.skill = const CursorSkillCapability(),
    this.nativeCommands = const CursorNativeCommands(),
    this.hookWriter = const CursorHookWriter(),
    this.prompt = const CursorPromptCapability(),
    CursorAcpCapability? acp,
    this.rewindExclude = const CursorRewindExclude(),
    this.managedProviderUsage = const CursorManagedProviderUsageCapability(),
  }) : plugin = plugin ?? CursorPluginCapability(environment: environment),
       aiHistory =
           aiHistory ?? CursorAiHistoryCapability(environment: environment),
       acp = acp ?? CursorAcpCapability(environment: environment);

  final CliExecutableCapability executable;
  final CursorMcpCapability mcp;
  final PluginCapability plugin;
  final TeamBehaviorCapability teamBehavior;
  final CursorSessionSelectionLaunch sessionSelection;
  final CursorWorkspaceBaseInfo workspaceBaseInfo;
  final WorkspaceTrustCapability workspaceTrust;
  final SessionCleanupCapability sessionCleanup;
  final CursorModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final CursorPermissionLaunch permissionLaunch;
  final UserExtraArgsProvider userExtraArgs;
  final HookCapability hookWriter;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final CursorAiHistoryCapability aiHistory;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final PromptCapability prompt;
  final CursorAcpCapability acp;
  final RewindExcludeCapability rewindExclude;
  final ManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => const AgentId('cursor');

  @override
  bool get isLaunchSupported => true;

  @override
  Iterable<CliCapability> get capabilities => [
    teamBehavior,
    sessionSelection,
    workspaceBaseInfo,
    workspaceTrust,
    sessionCleanup,
    modelLaunch,
    launchSecurity,
    permissionLaunch,
    userExtraArgs,
    executable,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    const CursorAcpToolCallMapper(),
    skill,
    nativeCommands,
    hookWriter,
    const StaticHookImportCapability(
      dialect: CursorHooksJsonDialect(),
      hookSupport: cursorHookSupport,
    ),
    prompt,
    mcp,
    plugin,
    acp,
    rewindExclude,
    managedProviderUsage,
  ];
}
