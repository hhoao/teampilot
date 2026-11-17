import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Hook support table for the cursor agent.
const cursorHookSupport = HookSupportCapability({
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
        nativeEvent: 'beforeSubmitPrompt',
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
      HookEvent.stop: HookCliSupport(supported: true, nativeEvent: 'stop'),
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
      HookEvent.shellCommandRequest: HookCliSupport(
        supported: true,
        approximate: true,
        nativeEvent: 'beforeShellExecution',
      ),
    });
