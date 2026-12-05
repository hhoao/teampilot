import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/hook_support.dart';
import 'package:teampilot_agent_copilot/src/hook_writer.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  test('maps Copilot camelCase events and leaves two unsupported', () {
    const writer = CopilotHookWriter();
    expect(writer.supportsMatcher, isTrue);
    expect(writer.supportsHttp, isTrue);
    expect(writer.supportsPolicy, isTrue);
    expect(writer.nativeEvent(HookEvent.sessionStart), 'sessionStart');
    expect(writer.nativeEvent(HookEvent.sessionEnd), 'sessionEnd');
    expect(
      writer.nativeEvent(HookEvent.userPromptSubmit),
      'userPromptSubmitted',
    );
    expect(writer.nativeEvent(HookEvent.preToolUse), 'preToolUse');
    expect(writer.nativeEvent(HookEvent.postToolUse), 'postToolUse');
    expect(
      writer.nativeEvent(HookEvent.postToolUseFailure),
      'postToolUseFailure',
    );
    expect(
      writer.nativeEvent(HookEvent.permissionRequest),
      'permissionRequest',
    );
    expect(writer.nativeEvent(HookEvent.stop), 'agentStop');
    expect(writer.nativeEvent(HookEvent.subagentStart), 'subagentStart');
    expect(writer.nativeEvent(HookEvent.subagentStop), 'subagentStop');
    expect(writer.nativeEvent(HookEvent.preCompact), 'preCompact');
    expect(writer.nativeEvent(HookEvent.notification), 'notification');
    expect(writer.nativeEvent(HookEvent.stopFailure), isNull);
    expect(writer.nativeEvent(HookEvent.shellCommandRequest), isNull);
    expect(writer.supportsEvent(HookEvent.stopFailure), isFalse);
    expect(
      copilotHookSupport.support(HookEvent.preToolUse).nativeEvent,
      'preToolUse',
    );
    expect(
      copilotHookSupport.support(HookEvent.stopFailure).supported,
      isFalse,
    );
  });

  test('writes a version-1 command hook with bash and matcher', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'h1',
          source: HookSource.userLibrary,
          event: HookEvent.preToolUse,
          matcher: 'Bash',
          action: const CommandHookAction.raw('echo hi'),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );

    expect(result.warnings, isEmpty);
    expect(result.scripts, isEmpty);
    expect(result.configFragments, {
      'hooks/teampilot.json': {
        'version': 1,
        'hooks': {
          'preToolUse': [
            {
              'type': 'command',
              'bash': 'echo hi',
              'matcher': 'Bash',
              'timeoutSec': 30,
            },
          ],
        },
      },
    });
  });

  test('policy stdout matches the native event', () {
    String scriptFor(HookEvent event, HookPolicy policy) {
      final result = const CopilotHookWriter().render(
        entries: [
          HookEntry(
            id: 'p',
            source: HookSource.userLibrary,
            event: event,
            action: const CommandHookAction.raw('echo hi'),
            policy: policy,
          ),
        ],
        ctx: const HookRenderContext(
          hooksDir: '/cfg/hooks',
          runner: null,
          glueBuilder: GlueScriptBuilder(),
        ),
      );
      return result.scripts.single.content;
    }

    final allowRequest = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'allow1',
          source: HookSource.userLibrary,
          event: HookEvent.permissionRequest,
          action: const CommandHookAction.raw('echo hi'),
          policy: HookPolicy.allow,
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );
    final fragment =
        allowRequest.configFragments['hooks/teampilot.json']!
            as Map<String, Object?>;
    final hooks = fragment['hooks']! as Map<String, Object?>;
    final list = hooks['permissionRequest']! as List<Object?>;
    final command = list.single as Map<String, Object?>;
    expect(command['type'], 'command');
    expect(command['bash'], '/cfg/hooks/teampilot-hook-allow1.sh');
    expect(
      allowRequest.scripts.single.content,
      contains('{"behavior":"allow"}'),
    );
    expect(allowRequest.scripts.single.content, isNot(contains('"decision"')));
    expect(
      scriptFor(HookEvent.permissionRequest, HookPolicy.deny),
      contains('{"behavior":"deny","message":"TeamPilot hook policy"}'),
    );
    expect(
      scriptFor(HookEvent.preToolUse, HookPolicy.allow),
      contains('{"permissionDecision":"allow"}'),
    );
    expect(
      scriptFor(HookEvent.preToolUse, HookPolicy.deny),
      contains(
        '{"permissionDecision":"deny","permissionDecisionReason":"TeamPilot hook policy"}',
      ),
    );
  });

  test('http hooks keep url and timeoutSec', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'http1',
          source: HookSource.userLibrary,
          event: HookEvent.notification,
          action: HttpHookAction(
            url: 'https://example.test/hook',
            headers: const {'X-Member': 'lead', 'Authorization': 'token'},
          ),
          timeout: const Duration(seconds: 8),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );
    final encoded = jsonEncode(result.configFragments);
    expect(encoded, contains('"type":"http"'));
    expect(encoded, contains('https://example.test/hook'));
    expect(encoded, contains('"timeoutSec":8'));
    expect(encoded, contains('"notification"'));
    final fragment =
        result.configFragments['hooks/teampilot.json']! as Map<String, Object?>;
    final hooks = fragment['hooks']! as Map<String, Object?>;
    final list = hooks['notification']! as List<Object?>;
    final http = list.single as Map<String, Object?>;
    expect(http['headers'], {'X-Member': 'lead', 'Authorization': 'token'});
  });

  test('unsupported events are warnings, not fragments', () {
    final result = const CopilotHookWriter().render(
      entries: [
        HookEntry(
          id: 'bad',
          source: HookSource.userLibrary,
          event: HookEvent.stopFailure,
          action: const CommandHookAction.raw('echo hi'),
        ),
      ],
      ctx: const HookRenderContext(
        hooksDir: '/cfg/hooks',
        runner: null,
        glueBuilder: GlueScriptBuilder(),
      ),
    );
    expect(result.warnings, ['hook_unsupported_event_bad_stopFailure']);
    final fragment =
        result.configFragments['hooks/teampilot.json']! as Map<String, Object?>;
    expect(fragment['hooks'], isEmpty);
  });
}
