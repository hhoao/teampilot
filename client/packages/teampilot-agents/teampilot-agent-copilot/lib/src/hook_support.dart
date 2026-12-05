import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Copilot CLI hook events use the camelCase names from the hooks reference.
///
/// `stopFailure` and `shellCommandRequest` have no Copilot event. Tool
/// permission for shell commands goes through `preToolUse`.
const copilotHookSupport = HookSupportCapability({
  HookEvent.sessionStart: HookCliSupport(
    supported: true,
    nativeEvent: 'sessionStart',
  ),
  HookEvent.sessionEnd: HookCliSupport(
    supported: true,
    nativeEvent: 'sessionEnd',
  ),
  HookEvent.userPromptSubmit: HookCliSupport(
    supported: true,
    nativeEvent: 'userPromptSubmitted',
  ),
  HookEvent.preToolUse: HookCliSupport(
    supported: true,
    nativeEvent: 'preToolUse',
  ),
  HookEvent.postToolUse: HookCliSupport(
    supported: true,
    nativeEvent: 'postToolUse',
  ),
  HookEvent.postToolUseFailure: HookCliSupport(
    supported: true,
    nativeEvent: 'postToolUseFailure',
  ),
  HookEvent.permissionRequest: HookCliSupport(
    supported: true,
    nativeEvent: 'permissionRequest',
  ),
  HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'agentStop'),
  HookEvent.subagentStart: HookCliSupport(
    supported: true,
    nativeEvent: 'subagentStart',
  ),
  HookEvent.subagentStop: HookCliSupport(
    supported: true,
    nativeEvent: 'subagentStop',
  ),
  HookEvent.preCompact: HookCliSupport(
    supported: true,
    nativeEvent: 'preCompact',
  ),
  HookEvent.notification: HookCliSupport(
    supported: true,
    nativeEvent: 'notification',
  ),
});
