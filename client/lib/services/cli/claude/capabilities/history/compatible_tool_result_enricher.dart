// Claude compatible tool-result enrichment lives in
// package:teampilot_agent_api (Spec 1/1B-7, §5.3). Re-export keeps all
// existing relative imports resolving unchanged.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show ClaudeCompatibleToolResultEnricher, ToolResultLineDecoder;
