// Contract lives in package:teampilot_agent_api (Spec 1/1B-3).
// Re-export keeps all 9 CLI implementations and the built-in registry's
// capability<TeamBehaviorCapability> lookups resolving without changes.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show TeamBehaviorCapability, MemberAgentPresetStyle;
