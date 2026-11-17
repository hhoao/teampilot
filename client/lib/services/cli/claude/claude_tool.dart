import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_common/agent_id.dart';
import 'capabilities/acp.dart';
import 'capabilities/acp_adapter_installer.dart';
import '../registry/capabilities/acp_settings_capability.dart';
import '../registry/capabilities/cli_transport_capability.dart';
import 'capabilities/provider.dart';
import '../registry/capabilities/provider_capability.dart';
import 'capabilities/session.dart';
import '../registry/cli_capability.dart';
import '../registry/cli_tool_definition.dart';
import 'capabilities/team_behavior.dart';
import 'capabilities/native_commands.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/prompt_launch.dart';
import 'capabilities/terminal_behavior.dart';
import 'capabilities/chat_interaction.dart';
import '../registry/capabilities/team_behavior_capability.dart';
import '../registry/capabilities/cli_session_capability.dart';
import '../registry/capabilities/headless_capability.dart';
import 'capabilities/history/ai_history_capability.dart';
import 'capabilities/usage/session_usage.dart';
import '../registry/capabilities/session_usage_capability.dart';
import 'capabilities/headless.dart';
import '../registry/capabilities/member_config_inspection_capability.dart';
import '../registry/capabilities/skill_capability.dart';
import '../registry/capabilities/native_command_capability.dart';
import '../registry/capabilities/chat_interaction_capability.dart';
import '../registry/capabilities/runtime_event_capability.dart';
import '../registry/capabilities/cli_executable_capability.dart';
import '../registry/capabilities/cli_launch_security_capability.dart';
import 'capabilities/mcp.dart';
import 'capabilities/plugin.dart';
import 'capabilities/prompt.dart';
import 'capabilities/executable.dart';
import '../registry/capabilities/prompt_capability.dart';
import '../registry/capabilities/plugin_capability.dart';
import '../registry/resources/default_resource_capability.dart';
import '../registry/config_profile/claude_family_hook_writer.dart';
import '../registry/capabilities/hook_capability.dart';
import '../registry/launch/user_extra_args_provider.dart';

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
    this.memberConfigInspection = const DefaultMemberConfigInspection(),
    this.plugin = const ClaudePluginCapability(),
    this.provider = const ClaudeProviderCapability(),

    this.headless = const ClaudeHeadlessCapability(),

    this.mcp = const ClaudeMcpCapability(),
    this.chatInteraction = const ClaudeChatInteraction(),
    this.runtimeEvents = const ClaudeChatInteraction(),
    this.aiHistory = const ClaudeAiHistoryCapability(),
    this.sessionUsage = const ClaudeSessionUsageCapability(),
    this.skill = const DefaultSkillCapability(),
    this.nativeCommands = const ClaudeNativeCommands(),

    this.prompt = const ClaudePromptCapability(),

    this.acp = const ClaudeAcpCapability(),
    this.acpSettings = const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: ClaudeAcpCapability.adapterName,
      adapterInstaller: ClaudeAcpAdapterInstaller(),
    ),
    this.transport = const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),

    HookCapability? hookWriter,
  }) : hookWriter =
           hookWriter ?? ClaudeFamilyHookWriter(hookSupport: claudeHookSupport);

  final ProviderCapability provider;
  final HookCapability hookWriter;

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final ClaudeTerminalBehavior terminalBehavior;
  final MemberConfigInspectionCapability memberConfigInspection;
  final PluginCapability plugin;
  final HeadlessCapability headless;
  final ClaudeMcpCapability mcp;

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
  final AcpSettingsCapability acpSettings;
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
    memberConfigInspection,
    plugin,
    provider,
    headless,
    mcp,
    chatInteraction,
    runtimeEvents,
    aiHistory,
    sessionUsage,
    skill,
    nativeCommands,
    prompt,
    hookWriter,
    acp,
    acpSettings,
    transport,
  ];
}
