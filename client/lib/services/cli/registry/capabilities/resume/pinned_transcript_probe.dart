// Locator moved to package:teampilot_agent_api (Spec 1/1B-6, §5.2 engine).
// Re-export keeps resume/history call sites resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        PinnedTranscriptProbeResult,
        probePinnedTranscript,
        pinnedTranscriptExists;
