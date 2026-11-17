// Shared definition lives in teampilot-agent-api (Spec 11 §89.8): it needs
// `@immutable`/`mapEquals`, and teampilot-common is Flutter-free.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show
        CommandHookAction,
        HookAction,
        HookEntry,
        HookPolicy,
        HookSource,
        HttpHookAction,
        NativePluginHookAction;
