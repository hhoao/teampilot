// Contract lives in package:teampilot_agent_api (Spec 1/1B-3).
// Re-export keeps existing relative imports across all CLI tool definitions
// and the built-in registry resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show CliTransport, CliTransportCapability;
