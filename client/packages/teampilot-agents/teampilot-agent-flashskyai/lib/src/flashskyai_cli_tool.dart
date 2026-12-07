import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'ai_history_capability.dart';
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
import 'hook_writer.dart';
import 'hook_support.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'team_behavior.dart';
import 'terminal_behavior.dart';
import 'widgets/flashskyai_member_agent_preset_field.dart';

/// FlashskyAI registry-facing tool definition.
///
/// Package-owned since Spec 11 §89.80. Host-owned provisioners (provider,
/// headless, plugin, MCP, member-config inspection) are attached by the app
/// registry via `decorate`.
final class FlashskyaiCliTool implements CliToolDefinition {
  FlashskyaiCliTool({
    AgentHostEnvironment environment = const AgentHostEnvironment.standard(),
    this.teamBehavior = const FlashskyaiTeamBehavior(),
    this.memberAgentPreset = const FlashskyaiMemberAgentPresetCapability(),
    this.sessionSelection = const FlashskyaiSessionSelectionLaunch(),
    this.workspaceBaseInfo = const FlashskyaiWorkspaceBaseInfo(),
    this.workspaceTrust = const FlashskyaiWorkspaceTrustCapability(),
    this.modelLaunch = const FlashskyaiModelLaunch(),
    this.launchSecurity = const FullAccessOnlyCliLaunchSecurityCapability(),
    this.permissionLaunch = const FlashskyaiPermissionLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.promptLaunch = const FlashskyaiPromptLaunch(),
    this.session = const FlashskyaiCliSessionCapability(),
    this.executable = const FlashskyaiExecutableCapability(),
    this.terminalBehavior = const FlashskyaiTerminalBehavior(),
    FlashskyaiPluginCapability? plugin,
    this.chatInteraction = const FlashskyaiChatInteraction(),
    this.runtimeEvents = const FlashskyaiChatInteraction(),
    FlashskyaiAiHistoryCapability? aiHistory,
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const FlashskyaiNativeCommands(),
    this.hookWriter = const FlashskyaiHookWriter(),
    this.prompt = const FlashskyaiPromptCapability(),
    this.rewindExclude = const FlashskyaiRewindExclude(),
  }) : plugin = plugin ?? FlashskyaiPluginCapability(environment: environment),
       aiHistory =
           aiHistory ?? FlashskyaiAiHistoryCapability(environment: environment);

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final FlashskyaiTerminalBehavior terminalBehavior;
  final PluginCapability plugin;
  final TeamBehaviorCapability teamBehavior;
  final MemberAgentPresetCapability memberAgentPreset;
  final FlashskyaiSessionSelectionLaunch sessionSelection;
  final FlashskyaiWorkspaceBaseInfo workspaceBaseInfo;
  final WorkspaceTrustCapability workspaceTrust;
  final FlashskyaiModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final FlashskyaiPermissionLaunch permissionLaunch;
  final FlashskyaiPromptLaunch promptLaunch;
  final UserExtraArgsProvider userExtraArgs;
  final HookCapability hookWriter;
  final PromptCapability prompt;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final FlashskyaiAiHistoryCapability aiHistory;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final RewindExcludeCapability rewindExclude;

  @override
  AgentId get id => const AgentId('flashskyai');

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
    userExtraArgs,
    promptLaunch,
    executable,
    session,
    terminalBehavior,
    plugin,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    skill,
    nativeCommands,
    hookWriter,
    const StaticHookImportCapability(
      dialect: ClaudeFamilyHooksJsonDialect(),
      hookSupport: flashskyaiHookSupport,
    ),
    prompt,
    rewindExclude,
  ];
}
