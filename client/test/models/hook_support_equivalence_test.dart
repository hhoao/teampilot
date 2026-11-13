import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/models/hook_event.dart'; // HookEvent / HookCliSupport data types
import 'package:teampilot/models/team_config.dart';
import 'package:teampilot/services/cli/registry/agent_ports/app_agent_registry.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

// Frozen copy of the pre-T3 108-entry static matrix, copied verbatim from BASE
// 64beb0e70 (client/lib/models/hook_event.dart). Spec 10.3 deletes the matrix
// from the app; this local copy keeps the equivalence gate substantive by
// pinning every (event, cli) expected value for the 154-combo comparison below.
const _legacyMatrix = {
  HookEvent.sessionStart: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'SessionStart'),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'SessionStart'),
    CliTool.cursor: HookCliSupport(
      supported: true,
      nativeEvent: 'sessionStart',
    ),
    CliTool.antigravity: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'SessionStart'),
  },
  HookEvent.sessionEnd: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'SessionEnd'),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'SessionEnd'),
    CliTool.qoderCn: HookCliSupport(supported: true, nativeEvent: 'SessionEnd'),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'SessionEnd'),
    CliTool.cursor: HookCliSupport(supported: true, nativeEvent: 'sessionEnd'),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'SessionEnd'),
  },
  HookEvent.userPromptSubmit: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.qoder: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.codex: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    CliTool.cursor: HookCliSupport(
      supported: true,
      nativeEvent: 'beforeSubmitPrompt',
    ),
    CliTool.opencode: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'chat.message',
    ),
    CliTool.antigravity: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'PreInvocation',
    ),
    CliTool.grok: HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
  },
  HookEvent.preToolUse: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'PreToolUse'),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'PreToolUse'),
    CliTool.qoderCn: HookCliSupport(supported: true, nativeEvent: 'PreToolUse'),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'PreToolUse'),
    CliTool.cursor: HookCliSupport(supported: true, nativeEvent: 'preToolUse'),
    CliTool.opencode: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'tool.execute.before',
    ),
    CliTool.antigravity: HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'PreToolUse'),
  },
  HookEvent.postToolUse: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'PostToolUse'),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'PostToolUse'),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'PostToolUse'),
    CliTool.cursor: HookCliSupport(supported: true, nativeEvent: 'postToolUse'),
    CliTool.opencode: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'tool.execute.after',
    ),
    CliTool.antigravity: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'PostToolUse'),
  },
  HookEvent.postToolUseFailure: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.qoder: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.codex: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    CliTool.cursor: HookCliSupport(
      supported: true,
      nativeEvent: 'postToolUseFailure',
    ),
    CliTool.grok: HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
  },
  HookEvent.permissionRequest: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.qoder: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.codex: HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    CliTool.opencode: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'permission.asked',
    ),
  },
  HookEvent.stop: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.codebuddy: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.qoderCn: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.flashskyai: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.cursor: HookCliSupport(supported: true, nativeEvent: 'stop'),
    CliTool.opencode: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'session.idle',
    ),
    CliTool.antigravity: HookCliSupport(supported: true, nativeEvent: 'Stop'),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'Stop'),
  },
  HookEvent.stopFailure: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'StopFailure'),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'StopFailure'),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'StopFailure'),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'StopFailure'),
  },
  // SubagentStart is registered where the CLI exposes a native start hook
  // AND has no authoritative in-flight snapshot to reconcile against:
  // agent-status assembly registers it so the attention cubit can count
  // concurrent children (parent Stop must wait for them).
  //
  // - codex: native start hook, no background snapshot.
  // - flashskyai: has `SubagentStart` (and `SubagentStop`) but no
  //   `background_tasks` — without the start half its `SubagentStop` is a
  //   no-op and a background subagent leaves the seat looking idle.
  // - cursor: has `subagentStart` / `subagentStop` (id in `subagent_id`);
  //   `subagentStop` was already registered but normalize dropped it, so the
  //   count never existed.
  // - claude: deliberately absent. Its `Stop` / `SubagentStop` payload
  //   carries an authoritative `background_tasks[]` snapshot that already
  //   covers background subagents, and reporting them through the
  //   attention axis would drag post-turn work back into "running" (see
  //   docs/superpowers/specs/2026-10-15-cross-cli-background-work-signal-design.md).
  HookEvent.subagentStart: {
    CliTool.codex: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStart',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStart',
    ),
    CliTool.cursor: HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStart',
    ),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'SubagentStart'),
  },
  HookEvent.subagentStop: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'SubagentStop'),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'SubagentStop'),
    CliTool.cursor: HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStop',
    ),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'SubagentStop'),
  },
  HookEvent.preCompact: {
    CliTool.claude: HookCliSupport(supported: true, nativeEvent: 'PreCompact'),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'PreCompact'),
    CliTool.qoderCn: HookCliSupport(supported: true, nativeEvent: 'PreCompact'),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'PreCompact'),
    CliTool.cursor: HookCliSupport(supported: true, nativeEvent: 'preCompact'),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'PreCompact'),
  },
  HookEvent.notification: {
    CliTool.claude: HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    CliTool.codebuddy: HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    CliTool.qoder: HookCliSupport(supported: true, nativeEvent: 'Notification'),
    CliTool.qoderCn: HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    CliTool.flashskyai: HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    CliTool.codex: HookCliSupport(supported: true, nativeEvent: 'Notification'),
    CliTool.grok: HookCliSupport(supported: true, nativeEvent: 'Notification'),
  },
  HookEvent.shellCommandRequest: {
    CliTool.codex: HookCliSupport(
      supported: true,
      nativeEvent: 'ShellCommandRequest',
    ),
    CliTool.cursor: HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'beforeShellExecution',
    ),
  },
};

void main() {
  setUp(() => AppAgentRegistry.instance.configureForTestWithNoopPorts());

  test('every (event, cli) matches the frozen legacy matrix', () {
    for (final event in HookEvent.values) {
      for (final cli in CliTool.values) {
        final legacy =
            _legacyMatrix[event]?[cli] ??
            const HookCliSupport(supported: false);
        final cap = AppAgentRegistry.instance.capability<HookSupportCapability>(
          cli.value,
        );
        expect(
          cap,
          isNotNull,
          reason: '${cli.value} missing HookSupportCapability',
        );
        final actual = cap!.support(event);
        expect(
          actual.supported,
          legacy.supported,
          reason: '$event/${cli.value}.supported',
        );
        expect(
          actual.approximate,
          legacy.approximate,
          reason: '$event/${cli.value}.approximate',
        );
        expect(
          actual.nativeEvent,
          legacy.nativeEvent,
          reason: '$event/${cli.value}.nativeEvent',
        );
      }
    }
  });
}
