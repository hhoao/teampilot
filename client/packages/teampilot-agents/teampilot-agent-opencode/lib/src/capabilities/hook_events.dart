import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';
import 'package:teampilot_common/teampilot_common.dart';

/// Native OpenCode event name for a TeamPilot hook event.
String? opencodeNativeEvent(HookEvent event) => switch (event) {
  HookEvent.userPromptSubmit => 'chat.message',
  HookEvent.preToolUse => 'tool.execute.before',
  HookEvent.postToolUse => 'tool.execute.after',
  HookEvent.permissionRequest => 'permission.asked',
  HookEvent.stop => 'session.idle',
  _ => null,
};
