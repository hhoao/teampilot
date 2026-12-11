import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';

import 'acp.dart';
import 'acp_tool_call_mapper.dart';
import 'ai_history_capability.dart';
import 'capabilities/defaults.dart';
import 'capabilities/executable.dart';
import 'capabilities/executable_cn.dart';
import 'capabilities/plugin.dart';
import 'capabilities/rewind_exclude.dart';
import 'capabilities/session.dart';
import 'hook_support.dart';
import 'hook_writer.dart';
import 'mcp.dart';
import 'prompt.dart';
import 'qoder_flavor.dart';
import 'managed_provider_usage.dart';
import 'session_usage.dart';

/// Qoder CLI (`qodercli` or `qoderclicn`), ACP-only.
///
/// Package-owned since Spec 11 §89.80; provider/plugin/headless/ACP settings
/// and member-config inspection stay host-side and are decorated by the app.
final class QoderCliTool implements CliToolDefinition {
  QoderCliTool({
    QoderFlavor flavor = QoderFlavor.global,
    QoderTeamBehavior teamBehavior = const QoderTeamBehavior(),
    CliExecutableCapability? executable,
    CliSessionCapability session = const QoderCliSessionCapability(),
    QoderTerminalBehavior terminalBehavior = const QoderTerminalBehavior(),
    QoderPluginCapability plugin = const QoderPluginCapability(),
    QoderChatInteraction chatInteraction = const QoderChatInteraction(),
    QoderChatInteraction runtimeEvents = const QoderChatInteraction(),
    SkillCapability skill = const DefaultSkillCapability(),
    QoderNativeCommands nativeCommands = const QoderNativeCommands(),
    QoderAiHistoryCapability? aiHistory,
    QoderSessionUsageCapability? sessionUsage,
    UserExtraArgsProvider userExtraArgs = const UserExtraArgsProvider(),
    QoderPromptCapability? prompt,
    QoderMcpCapability mcp = const QoderMcpCapability(),
    QoderHookWriter? hookWriter,
    QoderWorkspaceBaseInfo workspaceBaseInfo = const QoderWorkspaceBaseInfo(),
    CliLaunchSecurityCapability launchSecurity =
        const AcpAskFullAccessCliLaunchSecurityCapability(),
    QoderAcpCapability? acp,
    this.rewindExclude = const QoderRewindExclude(),
    SessionCleanupCapability? sessionCleanup,
  }) : _flavor = flavor,
       managedProviderUsage = QoderManagedProviderUsageCapability(flavor),
       sessionCleanup = sessionCleanup ?? qoderSessionCleanupForFlavor(flavor),
       teamBehavior = teamBehavior,
       executable = executable ?? qoderExecutableForFlavor(flavor),
       session = session,
       terminalBehavior = terminalBehavior,
       plugin = plugin,
       chatInteraction = chatInteraction,
       runtimeEvents = runtimeEvents,
       skill = skill,
       nativeCommands = nativeCommands,
       aiHistory = aiHistory ?? QoderAiHistoryCapability(flavor: flavor),
       sessionUsage =
           sessionUsage ?? QoderSessionUsageCapability(flavor: flavor),
       userExtraArgs = userExtraArgs,
       prompt = prompt ?? QoderPromptCapability(flavor: flavor),
       mcp = mcp,
       hookWriter =
           hookWriter ??
           QoderHookWriter(flavor: flavor, hookSupport: qoderHookSupport),
       workspaceBaseInfo = workspaceBaseInfo,
       launchSecurity = launchSecurity,
       acp =
           acp ??
           QoderAcpCapability(
             transcriptFallbackPrefix: flavor.cli.value,
             configDirEnvKey: flavor.configDirEnvKey,
             tokenUsageEnvKey: flavor.tokenUsageEnvKey,
           );

  final QoderFlavor _flavor;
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
  final QoderSessionUsageCapability sessionUsage;
  final UserExtraArgsProvider userExtraArgs;
  final PromptCapability prompt;
  final McpCapability mcp;
  final HookCapability hookWriter;
  final WorkspaceBaseInfoCapability workspaceBaseInfo;
  final CliLaunchSecurityCapability launchSecurity;
  final AcpCapability acp;
  final RewindExcludeCapability rewindExclude;
  final SessionCleanupCapability sessionCleanup;
  final QoderManagedProviderUsageCapability managedProviderUsage;

  @override
  AgentId get id => _flavor.cli;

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
    const QoderAcpToolCallMapper(),
    sessionUsage,
    userExtraArgs,
    prompt,
    mcp,
    hookWriter,
    StaticHookImportCapability(
      dialect: const ClaudeFamilyHooksJsonDialect(),
      hookSupport: qoderHookSupport,
    ),
    workspaceBaseInfo,
    launchSecurity,
    acp,
    rewindExclude,
    sessionCleanup,
    managedProviderUsage,
  ];
}

/// Disposable runtime paths for a Qoder flavor: `logs` is debug output;
/// `file-history` holds per-edit backups; the CN build also keeps scratch state
/// under `tmp`.
SessionCleanupCapability qoderSessionCleanupForFlavor(QoderFlavor flavor) =>
    flavor.isCn
    ? const DeclaredSessionCleanupCapability(
        disposableLogPaths: ['logs', 'file-history', 'tmp'],
      )
    : const DeclaredSessionCleanupCapability(
        disposableLogPaths: ['logs', 'file-history'],
      );

CliExecutableCapability qoderExecutableForFlavor(QoderFlavor flavor) =>
    flavor.isCn
    ? const QoderCnExecutableCapability()
    : const QoderExecutableCapability();
