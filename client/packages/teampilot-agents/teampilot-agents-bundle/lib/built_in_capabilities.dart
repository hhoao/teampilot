/// App-facing facade over the implementations the built-in agent packages own.
///
/// The app may only depend on `teampilot_common`, `teampilot_agent_api` and
/// `teampilot_agents_bundle` (design spec §4.2), so the bundle re-exports the
/// concrete capability classes and per-agent constants here. A host file that
/// still composes a legacy `CliToolDefinition` keeps one line:
///
/// ```dart
/// export 'package:teampilot_agents_bundle/built_in_capabilities.dart'
///     show CodexTerminalBehavior;
/// ```
///
/// Most exports here are const and port-free, so they can be built before
/// `AppAgentRegistry` is configured. Capabilities that need
/// `AgentContext.ports` must be resolved from the registry instead.
library;

export 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart'
    show
        AntigravityAcpCapability,
        AntigravityPromptCapability,
        AntigravityPromptPaths,
        AntigravityAiHistoryCapability,
        AntigravityAcpTranslator,
        AntigravityHeadlessCapability,
        AntigravityHookWriter,
        AntigravityMcpCapability,
        AntigravityNativeCommands,
        AntigravitySessionUsageCapability,
        antigravityHookSupport,
        AntigravityTeamBehavior,
        AntigravityChatInteraction,
        AntigravityTerminalBehavior,
        AntigravityCliTool;
export 'package:teampilot_agent_claude/teampilot_agent_claude.dart'
    show
        ClaudeAcpBackgroundTranscriptSource,
        ClaudeAcpCapability,
        ClaudeAcpTranslator,
        ClaudeAcpAuthSource,
        ClaudeAcpAuth,
        ClaudeAiHistoryCapability,
        ClaudeChatInteraction,
        ClaudePromptCapability,
        ClaudeSessionUsageCapability,
        ClaudeTeamRosterService,
        ClaudeTeamBehavior,
        claudeHookSupport,
        ClaudeSessionSelectionLaunch,
        ClaudePermissionLaunch,
        ClaudeCliTool;
export 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart'
    show
        CodebuddyAcpCapability,
        CodebuddyPromptCapability,
        CodebuddyAcpTranslator,
        CodebuddyAiHistoryCapability,
        CodebuddyHookWriter,
        CodebuddyMcpCapability,
        CodebuddySessionUsageCapability,
        codebuddyHookSupport,
        CodebuddyTeamBehavior,
        CodebuddyChatInteraction,
        CodebuddyTerminalBehavior,
        CodebuddyWorkspaceBaseInfo,
        CodebuddyNativeCommands,
        codebuddyMixedNativeTeamDenyTools,
        codebuddyMixedLeadExtraDenyTools,
        CodebuddyCliTool;
export 'package:teampilot_agent_codex/teampilot_agent_codex.dart'
    show
        CodexAcpAuth,
        CodexPromptCapability,
        CodexAiHistoryCapability,
        CodexAcpAuthSource,
        CodexAcpCapability,
        CodexAcpTranslator,
        CodexChatInteraction,
        CodexHttpHookScript,
        CodexHookWriter,
        CodexNativeCommands,
        CodexRootRollout,
        CodexSessionUsageCapability,
        CodexTeamBehavior,
        CodexTerminalBehavior,
        codexHookSupport,
        codexRolloutId,
        isCodexSubagentSessionMeta,
        pickCodexRootRollout,
        CodexSessionSelectionLaunch,
        CodexPermissionLaunch,
        CodexCliTool;
export 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart'
    show
        CursorChatInteraction,
        CursorHookWriter,
        CursorAuthArtifacts,
        cursorTerminalStillRunning,
        cursorSubagentTranscriptEnded,
        CursorBackgroundLivenessProbe,
        CursorAcpCapability,
        CursorAcpTranslator,
        SharedToolCallResolvers,
        AiHistoryCapability,
        isCursorResultMissing,
        ToolResultEnricher,
        parseCursorTerminalFile,
        normalizeCursorTaskPrompt,
        cursorAgentTranscriptsRootFor,
        SubagentSideResolver,
        locateCursorTranscriptPath,
        locateCursorTranscript,
        appendCursorJsonlEvent,
        AiTranscriptAdapter,
        CursorAiTranscriptAdapter,
        CursorTerminalFile,
        CursorSideResolver,
        CursorTerminalToolResultEnricher,
        CursorToolCallResolvers,
        CursorLaunchEnvironment,
        CursorAiHistoryCapability,
        CursorWindowsHomeJunction,
        CursorSessionConfigDir,
        CursorRoleRuleWriter,
        CursorHomePlatform,
        CursorHomeLayout,
        CursorPromptCapability,
        CursorTeamBehavior,
        CursorMcpCapability,
        CursorNativeCommands,
        cursorHookSupport,
        mergeCursorHooksConfig,
        CursorSessionSelectionLaunch,
        CursorPermissionLaunch;
export 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart'
    show
        FlashskyaiAiHistoryCapability,
        FlashskyaiPromptCapability,
        FlashskyaiChatInteraction,
        FlashskyaiHookWriter,
        FlashskyaiTeamBehavior,
        FlashskyaiNativeCommands,
        FlashskyaiTerminalBehavior,
        flashskyaiHookSupport,
        flashskyaiStopIdleScript,
        flashskyaiStopIdleScriptFileName,
        flashskyaiStopIdleScriptForHttp,
        mergeFlashskyaiStopIdleHook,
        FlashskyaiSessionSelectionLaunch,
        FlashskyaiCliTool;
export 'package:teampilot_agent_gemini/teampilot_agent_gemini.dart'
    show
        GeminiAcpCapability,
        GeminiBootstrapEntry,
        GeminiCliTool,
        GeminiPromptCapability,
        GeminiAcpTranslator,
        GeminiAiHistoryCapability,
        GeminiProviderCapability,
        GeminiModelCatalog,
        GeminiHookWriter,
        GeminiMcpCapability,
        GeminiNativeCommands,
        GeminiSessionUsageCapability;
export 'package:teampilot_agent_grok/teampilot_agent_grok.dart'
    show
        GrokAcpCapability,
        GrokMcpCapability,
        GrokPromptCapability,
        GrokAcpNoPtyFallback,
        GrokAcpTranslator,
        GrokAcpUsageLog,
        GrokAiHistoryCapability,
        GrokConstants,
        GrokHookWriter,
        GrokNativeCommands,
        GrokSessionUsageCapability,
        grokHookSupport,
        GrokTeamBehavior,
        GrokChatInteraction,
        GrokTerminalBehavior,
        GrokCliTool;
export 'package:teampilot_agent_opencode/teampilot_agent_opencode.dart'
    show
        OpencodeAcpCapability,
        OpencodeToolCallResolvers,
        resolveOpencodeSqliteReadPath,
        resolveOpencodeNativeSessionIdFromSqlite,
        resolveOpencodeNativeSessionId,
        opencodeSqliteMainExists,
        opencodeNewestSessionId,
        copyOpencodeSqliteSnapshot,
        OpencodeSqliteReadHandle,
        SqliteQueryFn,
        OpencodeSqliteWorkerPool,
        OpencodeHistoryIncrementalState,
        OpencodeAiTranscriptAdapter,
        OpencodeToolOutputBackfillEnricher,
        SessionUsageCapability,
        opencodeLiveCacheToken,
        opencodeDataDirFromEnv,
        locateOpencodeTranscriptIncremental,
        OpencodeHistoryIncrementalRefresher,
        OpencodeAiHistoryCapability,
        SqliteFragmentData,
        AiTranscriptIncrementalState,
        locateOpencodeTranscript,
        AiTranscriptPageReader,
        opencodeChildSessionId,
        OpencodeSideResolver,
        clearOpencodeParentMemo,
        OpencodeSessionUsageCapability,
        locateOpencodeTranscriptForSession,
        OpencodeTranscriptPageReader,
        OpencodePromptCapability,
        OpencodeAcpTranslator,
        OpencodeChatInteraction,
        OpencodeNativeCommands,
        OpencodeTeamBehavior,
        OpencodeTerminalBehavior,
        opencodeAgentStatusPluginFileName,
        opencodeAgentStatusPluginSource,
        opencodeEnableQuestionToolEnvKey,
        OpencodeSessionSelectionLaunch,
        OpencodeModelLaunch,
        OpencodePermissionLaunch,
        OpencodeUserExtraArgsLaunch;
export 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart'
    show
        QoderAcpBackgroundTranscriptSource,
        QoderPromptCapability,
        QoderAcpCapability,
        QoderAcpTranslator,
        QoderAiHistoryCapability,
        QoderFlavor,
        QoderHookWriter,
        QoderMcpCapability,
        QoderSessionUsageCapability,
        qoderHookSupport,
        QoderTeamBehavior,
        QoderChatInteraction,
        QoderTerminalBehavior,
        QoderWorkspaceBaseInfo,
        QoderNativeCommands,
        qoderMixedNativeTeamDenyTools,
        qoderMixedLeadExtraDenyTools,
        QoderCliTool;
export 'package:teampilot_agent_qoder_cn/teampilot_agent_qoder_cn.dart'
    show qoderCnHookSupport;
