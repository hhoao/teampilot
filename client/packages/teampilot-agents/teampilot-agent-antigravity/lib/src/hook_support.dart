import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Hook support table for the antigravity agent.
const antigravityHookSupport = HookSupportCapability({
      HookEvent.sessionStart: HookCliSupport(
        supported: true,
        nativeEvent: 'SessionStart',
      ),
      HookEvent.userPromptSubmit: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'PreInvocation',
      ),
      HookEvent.preToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PreToolUse',
      ),
      HookEvent.postToolUse: HookCliSupport(
        supported: true,
        nativeEvent: 'PostToolUse',
      ),
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    });
