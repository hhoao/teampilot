// Contract lives in package:teampilot_agent_api/history (Spec 1/1B-8, §5.2).
// Re-export keeps all existing relative imports resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        AiHistoryCapability,
        AiHistoryCursor,
        AiHistoryPage,
        AiTranscriptIncrementalRefresher,
        AiTranscriptIncrementalResult,
        AiTranscriptIncrementalState,
        AiTranscriptLineAppend,
        AiTranscriptPageReader,
        ResumeBinding,
        ResumeContext;
