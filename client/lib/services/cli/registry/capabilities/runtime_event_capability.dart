import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

import 'hook_event_capability.dart';

// Contract lives in teampilot-agent-api (Spec 11 §89.8); the app-side file keeps
// only the hook-entry builder that needs the live agent registry.
export 'package:teampilot_agent_api/teampilot_agent_api.dart'
    show RuntimeEventCapability, RuntimeEventHookContext;

/// Shared HookEntry shape for the existing endpoint contract.
///
/// Per-CLI capabilities opt into this helper rather than a provider installing
/// its own files. Native event names are kept in the endpoint query so a hook
/// payload which omits its event name is still normalized correctly.
List<HookEntry> managedRuntimeEventHookEntries({
  required AgentIdentityRef cli,
  required RuntimeEventHookContext context,
}) {
  const events = [
    HookEvent.permissionRequest,
    HookEvent.preToolUse,
    HookEvent.postToolUse,
    HookEvent.postToolUseFailure,
    HookEvent.stop,
    HookEvent.stopFailure,
    HookEvent.userPromptSubmit,
    HookEvent.subagentStart,
    HookEvent.subagentStop,
  ];
  const matcherEvents = {
    HookEvent.permissionRequest,
    HookEvent.preToolUse,
    HookEvent.postToolUse,
    HookEvent.postToolUseFailure,
  };
  final headers = context.endpoint.headersFor(context.memberId);
  return [
    for (final event in events)
      HookEntry(
        id: 'teampilot-runtime-event-${event.name}',
        source: HookSource.managed,
        event: event,
        matcher: matcherEvents.contains(event) ? '*' : null,
        action: HttpHookAction(
          url: agentStatusHookUrl(
            context.endpoint.url,
            HookEventCapability.nativeEvent(event, cli.agentId) ?? event.name,
          ),
          headers: headers,
        ),
        // PreToolUse holds for chat approval (AskUserQuestion / ExitPlanMode).
        // PermissionRequest shares the long cap so an ExitPlanMode plan
        // confirmation can be held for an in-chat decision; other tools'
        // events are answered `{}` immediately by the gateway, so the cap is
        // never reached for them.
        timeout:
            event == HookEvent.preToolUse ||
                event == HookEvent.permissionRequest
            ? const Duration(days: 1)
            : const Duration(seconds: 5),
      ),
  ];
}
