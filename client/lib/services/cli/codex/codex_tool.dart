import 'package:teampilot_common/agent_id.dart';
import 'capabilities/acp.dart';
import 'capabilities/acp_adapter_installer.dart';
import '../registry/capabilities/acp_settings_capability.dart';
import 'capabilities/provider.dart';
import '../registry/capabilities/provider_capability.dart';
import 'capabilities/session.dart';
import '../registry/capabilities/cli_transport_capability.dart';
import '../registry/cli_capability.dart';
import '../registry/cli_tool_definition.dart';
import 'capabilities/skill.dart';
import 'capabilities/native_commands.dart';
import 'capabilities/team_behavior.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/workspace_base_info.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/chat_interaction.dart';
import 'capabilities/terminal_behavior.dart';
import '../registry/capabilities/cli_session_capability.dart';
import '../registry/capabilities/team_behavior_capability.dart';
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
import '../registry/capabilities/plugin_capability.dart';
import 'provider/codex_hook_writer.dart';
import '../registry/capabilities/hook_capability.dart';
import 'capabilities/prompt.dart';
import 'capabilities/executable.dart';
import '../registry/capabilities/prompt_capability.dart';
import '../registry/launch/user_extra_args_provider.dart';

final class CodexCliTool implements CliToolDefinition {
  CodexCliTool({
    this.teamBehavior = const CodexTeamBehavior(),
    this.sessionSelection = const CodexSessionSelectionLaunch(),
    this.workspaceBaseInfo = const CodexWorkspaceBaseInfo(),
    this.modelLaunch = const CodexModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const CodexPermissionLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.session = const CodexCliSessionCapability(),
    this.executable = const CodexExecutableCapability(),
    this.terminalBehavior = const CodexTerminalBehavior(),
    this.memberConfigInspection = const DefaultMemberConfigInspection(),
    this.plugin = const CodexPluginCapability(),
    this.headless = const CodexHeadlessCapability(),
    this.mcp = const CodexMcpCapability(),
    this.chatInteraction = const CodexChatInteraction(),
    this.runtimeEvents = const CodexChatInteraction(),
    this.aiHistory = const CodexAiHistoryCapability(),
    this.sessionUsage = const CodexSessionUsageCapability(),
    this.skill = const CodexSkillCapability(),
    this.nativeCommands = const CodexNativeCommands(),
    this.prompt = const CodexPromptCapability(),
    this.hookWriter = const CodexHookWriter(),
    this.acp = const CodexAcpCapability(),
    this.acpSettings = const DefaultAcpSettingsCapability(
      usesSeparateAdapter: true,
      adapterExecutableName: CodexAcpCapability.adapterName,
      adapterInstaller: CodexAcpAdapterInstaller(),
    ),
    this.transport = const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
    CodexProviderCapability? provider,
  }) : provider = provider ?? CodexProviderCapability();

  final ProviderCapability provider;

  final CliSessionCapability session;
  final CliExecutableCapability executable;
  final CodexTerminalBehavior terminalBehavior;
  final MemberConfigInspectionCapability memberConfigInspection;
  final PluginCapability plugin;
  final HeadlessCapability headless;
  final CodexMcpCapability mcp;

  final TeamBehaviorCapability teamBehavior;
  final CodexSessionSelectionLaunch sessionSelection;
  final CodexWorkspaceBaseInfo workspaceBaseInfo;
  final CodexModelLaunch modelLaunch;
  final CliLaunchSecurityCapability launchSecurity;
  final CodexPermissionLaunch permissionLaunch;
  final UserExtraArgsProvider userExtraArgs;
  final ChatInteractionCapability chatInteraction;
  final RuntimeEventCapability runtimeEvents;
  final CodexAiHistoryCapability aiHistory;
  final SessionUsageCapability sessionUsage;
  final SkillCapability skill;
  final NativeCommandCapability nativeCommands;
  final HookCapability hookWriter;
  final PromptCapability prompt;
  final CodexAcpCapability acp;
  final AcpSettingsCapability acpSettings;
  final CliTransportCapability transport;

  @override
  AgentIdentityRef get id => const AgentId('codex');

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
