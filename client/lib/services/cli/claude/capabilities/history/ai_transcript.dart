// Claude transcript locator lives in package:teampilot_agent_api (Spec 1/1B-7,
// §5.2). Re-export keeps all existing relative imports resolving unchanged.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        ClaudeAiTranscriptAdapter,
        locateClaudeTranscript,
        locateClaudeTranscriptPath;
