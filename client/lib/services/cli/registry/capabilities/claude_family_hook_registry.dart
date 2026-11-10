// Shared engine lives in package:teampilot_common/claude_family (Spec 1/1B-3, §5.1).
// Re-export keeps claude/flashskyai hook writers resolving without changes.
export 'package:teampilot_common/teampilot_common.dart' show mergeHooksInto;
