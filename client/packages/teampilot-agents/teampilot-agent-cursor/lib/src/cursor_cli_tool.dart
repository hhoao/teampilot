import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'ai_history_capability.dart';
import 'capabilities/executable.dart';
import 'capabilities/model_launch.dart';
import 'capabilities/permission_launch.dart';
import 'capabilities/plugin.dart';
import 'capabilities/session_selection_launch.dart';
import 'capabilities/skill.dart';
import 'capabilities/workspace_base_info.dart';
import 'chat_interaction.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'native_commands.dart';
import 'prompt.dart';
import 'team_behavior.dart';

/// Cursor CLI (`cursor-agent`). Standalone and mixed-mode (HOME isolation +
/// provider auth) embedded terminal.
///
/// Package-owned since Spec 11 §89.80; provider, session lifecycle, terminal
/// behavior, skill/plugin/headless and ACP settings stay host-side and are
/// decorated by the app.
final class CursorCliTool implements CliToolDefinition {
  CursorCliTool({
    this.teamBehavior = const CursorTeamBehavior(),
    this.sessionSelection = const CursorSessionSelectionLaunch(),
    this.workspaceBaseInfo = const CursorWorkspaceBaseInfo(),
    this.modelLaunch = const CursorModelLaunch(),
    this.launchSecurity = const AcpAskFullAccessCliLaunchSecurityCapability(),
    this.permissionLaunch = const CursorPermissionLaunch(),
    this.userExtraArgs = const UserExtraArgsProvider(),
    this.executable = const CursorExecutableCapability(),
    this.mcp = const CursorMcpCapability(),
    this.plugin = const CursorPluginCapability(),
    this.chatInteraction = const CursorChatInteraction(),
    this.runtimeEvents = const CursorChatInteraction(),
    this.aiHistory = const CursorAiHistoryCapability(),
    this.skill = const CursorSkillCapability(),
    this.nativeCommands = const CursorNativeCommands(),
    this.hookWriter = const CursorHookWriter(),
    this.prompt = const CursorPromptCapability(),
    this.acp = const CursorAcpCapability(),
    this.transport = const CliTransportCapability(
      supported: {CliTransport.pty, CliTransport.acp},
    ),
  });

  final CliExecutableCapability executable;
  final CursorMcpCapability mcp;
  final PluginCapability plugin;
  final TeamBehaviorCapability teamBehavior;
  final CursorSessionSelectionLaunch sessionSelection;
  final CursorWorkspaceBaseInfo workspaceBaseInfo;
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
  final CliTransportCapability transport;

  @override
  AgentIdentityRef get id => const AgentId('cursor');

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
    chatInteraction,
    runtimeEvents,
    aiHistory,
    skill,
    nativeCommands,
    hookWriter,
    prompt,
    mcp,
    plugin,
    acp,
    transport,
  ];
}
