// Transitional facade (Spec 1/1B): the capability contract now lives in
// `teampilot-agent-api`. All existing relative imports keep resolving.
// Spec 10 removes this facade when it rewrites app import sites.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CtrlCTurnInterrupt,
        TerminalBehaviorCapability,
        TerminalPathDropBehavior,
        TerminalPathDropMode,
        TurnInterruptPlan;
