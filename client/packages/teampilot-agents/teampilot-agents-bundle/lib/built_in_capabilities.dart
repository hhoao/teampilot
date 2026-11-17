/// App-facing facade over the capability implementations the built-in agent
/// packages own.
///
/// The app may only depend on `teampilot_common`, `teampilot_agent_api` and
/// `teampilot_agents_bundle` (design spec §4.2), so the bundle re-exports the
/// concrete `AgentCapability` classes here. A host file that still composes a
/// legacy `CliToolDefinition` keeps one line:
///
/// ```dart
/// export 'package:teampilot_agents_bundle/built_in_capabilities.dart'
///     show CodexTerminalBehavior;
/// ```
///
/// Every export here is a **const, port-free** capability: it can be built
/// before `AppAgentRegistry` is configured. Capabilities that need
/// `AgentContext.ports` must be resolved from the registry instead.
library;

export 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart'
    show
        AntigravityMcpCapability,
        AntigravityNativeCommands,
        AntigravitySessionUsageCapability;
export 'package:teampilot_agent_codex/teampilot_agent_codex.dart'
    show
        CodexChatInteraction,
        CodexNativeCommands,
        CodexTeamBehavior,
        CodexTerminalBehavior;
export 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart'
    show CursorChatInteraction, CursorMcpCapability, CursorNativeCommands;
export 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart'
    show
        FlashskyaiChatInteraction,
        FlashskyaiNativeCommands,
        FlashskyaiTerminalBehavior;
export 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart'
    show
        GeminiMcpCapability,
        GeminiNativeCommands,
        GeminiSessionUsageCapability;
export 'package:teampilot_agent_grok/teampilot_agent_grok.dart'
    show GrokConstants, GrokNativeCommands, GrokSessionUsageCapability;
export 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart'
    show
        OpencodeChatInteraction,
        OpencodeNativeCommands,
        OpencodeTeamBehavior,
        OpencodeTerminalBehavior,
        opencodeAgentStatusPluginFileName,
        opencodeAgentStatusPluginSource;
export 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart'
    show CodebuddyMcpCapability, CodebuddySessionUsageCapability;
export 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart'
    show QoderFlavor, QoderMcpCapability, QoderSessionUsageCapability;
export 'package:teampilot_agent_claude/teampilot_agent_claude.dart'
    show ClaudeChatInteraction, ClaudeSessionUsageCapability;
export 'package:teampilot_agent_codex/teampilot_agent_codex.dart'
    show
        CodexRootRollout,
        codexRolloutId,
        isCodexSubagentSessionMeta,
        pickCodexRootRollout;
export 'package:teampilot_agent_codex/teampilot_agent_codex.dart'
    show CodexSessionUsageCapability;
