// Implementation lives in teampilot-agent-api (Spec 11 §89.79).
// The legacy registry keeps the same type; the storage field is the narrow
// AgentHomeStorage port so an agent package can own its bootstrap entry.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show CliBootstrap, CliBootstrapEntry;
