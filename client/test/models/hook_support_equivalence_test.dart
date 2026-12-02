import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_common/teampilot_common.dart'; // HookEvent / HookCliSupport data types
import 'package:teampilot/services/host/agent_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agents_bundle/register_all.g.dart';

// Frozen copy of the pre-T3 108-entry static matrix, copied verbatim from BASE
// 64beb0e70 (client/lib/models/hook_event.dart). Spec 10.3 deletes the matrix
// from the app; this local copy keeps the equivalence gate substantive by
// pinning every (event, cli) expected value for the 154-combo comparison below.
final _legacyMatrix = {
  HookEvent.sessionStart: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'sessionStart',
    ),
    const AgentId('antigravity'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionStart',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'sessionStart',
    ),
  },
  HookEvent.sessionEnd: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'sessionEnd',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'SessionEnd',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'sessionEnd',
    ),
  },
  HookEvent.userPromptSubmit: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'beforeSubmitPrompt',
    ),
    const AgentId('opencode'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'chat.message',
    ),
    const AgentId('antigravity'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'PreInvocation',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'UserPromptSubmit',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'userPromptSubmitted',
    ),
  },
  HookEvent.preToolUse: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'preToolUse',
    ),
    const AgentId('opencode'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'tool.execute.before',
    ),
    const AgentId('antigravity'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreToolUse',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'preToolUse',
    ),
  },
  HookEvent.postToolUse: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'postToolUse',
    ),
    const AgentId('opencode'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'tool.execute.after',
    ),
    const AgentId('antigravity'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUse',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'postToolUse',
    ),
  },
  HookEvent.postToolUseFailure: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'postToolUseFailure',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'PostToolUseFailure',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'postToolUseFailure',
    ),
  },
  HookEvent.permissionRequest: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'PermissionRequest',
    ),
    const AgentId('opencode'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'permission.asked',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'permissionRequest',
    ),
  },
  HookEvent.stop: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'stop',
    ),
    const AgentId('opencode'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'session.idle',
    ),
    const AgentId('antigravity'): HookCliSupport(
      supported: true,
      nativeEvent: 'Stop',
    ),
    const AgentId('grok'): HookCliSupport(supported: true, nativeEvent: 'Stop'),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'agentStop',
    ),
  },
  HookEvent.stopFailure: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'StopFailure',
    ),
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
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStart',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStart',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStart',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStart',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStart',
    ),
  },
  HookEvent.subagentStop: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStop',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'SubagentStop',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'subagentStop',
    ),
  },
  HookEvent.preCompact: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      nativeEvent: 'preCompact',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'PreCompact',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'preCompact',
    ),
  },
  HookEvent.notification: {
    const AgentId('claude'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('codebuddy'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('qoder'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('qoder-cn'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('flashskyai'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('grok'): HookCliSupport(
      supported: true,
      nativeEvent: 'Notification',
    ),
    const AgentId('copilot'): HookCliSupport(
      supported: true,
      nativeEvent: 'notification',
    ),
  },
  HookEvent.shellCommandRequest: {
    const AgentId('codex'): HookCliSupport(
      supported: true,
      nativeEvent: 'ShellCommandRequest',
    ),
    const AgentId('cursor'): HookCliSupport(
      supported: true,
      approximate: true,
      nativeEvent: 'beforeShellExecution',
    ),
  },
};

void main() {
  setUp(() => AgentCatalog.instance.configureForTestWithNoopPorts());

  test('every (event, cli) matches the frozen legacy matrix', () {
    for (final event in HookEvent.values) {
      for (final cli in builtInAgentIds) {
        final legacy =
            _legacyMatrix[event]?[cli] ??
            const HookCliSupport(supported: false);
        final cap = AgentCatalog.instance.capability<HookSupportCapability>(
          cli,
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
