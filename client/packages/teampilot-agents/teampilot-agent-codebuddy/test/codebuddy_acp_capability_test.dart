import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

import 'support/in_memory_filesystem.dart';

void main() {
  test('launchArgCandidates is `codebuddy --acp`', () {
    const cap = CodebuddyAcpCapability();
    expect(cap.launchArgCandidates('/usr/bin/codebuddy'), [
      ['/usr/bin/codebuddy', '--acp'],
    ]);
  });

  test('agentExecutable is the CLI binary (no separate adapter)', () {
    const cap = CodebuddyAcpCapability();
    expect(cap.agentExecutable('/usr/bin/codebuddy'), '/usr/bin/codebuddy');
  });

  test('buildEnvironment isolates CODEBUDDY_CONFIG_DIR and keeps base env', () {
    const cap = CodebuddyAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/sessions/s1/codebuddy',
      workingDirectory: '/work',
      baseEnv: const {'HOME': '/home/me'},
    );
    expect(env['CODEBUDDY_CONFIG_DIR'], '/runtime/sessions/s1/codebuddy');
    expect(env['HOME'], '/home/me', reason: 'base env preserved');
    expect(env.containsKey('SURFACE'), isFalse);
  });

  test('does not authenticate: existing CLI login is reused', () async {
    const cap = CodebuddyAcpCapability();
    expect(cap.authenticateMethodId, isNull);
    expect(await cap.resolveAuthenticateMethodId({'HOME': '/x'}), isNull);
  });

  test('MCP is config-only (no session/new forwarding)', () {
    const cap = CodebuddyAcpCapability();
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.sessionNewMeta(const {}), isEmpty);
  });

  test('exposes the codebuddy translator', () {
    const cap = CodebuddyAcpCapability();
    expect(cap.translator, isA<CodebuddyAcpTranslator>());
    expect(cap.translator.flagCandidates, const ['--acp']);
    expect(cap.translator.blockingClientMethods, isEmpty);
    expect(cap.translator.notificationClientMethods, const [
      '_codebuddy.ai/command',
      '_codebuddy.ai/modResidentInvalidate',
    ]);
  });

  test('maps auth_required errors to the not-logged-in sentinel', () {
    const translator = CodebuddyAcpTranslator();
    final translated = translator.translateStopError(
      RpcError(
        code: ErrorCode.authRequired.code,
        message: 'Authentication required',
      ),
      suppressAbort: true,
    );
    expect(translated, acpStopAuthRequired);
  });

  test('keeps other RPC errors readable', () {
    const translator = CodebuddyAcpTranslator();
    final translated = translator.translateStopError(
      RpcError(code: ErrorCode.internalError.code, message: 'boom'),
      suppressAbort: true,
    );
    expect(translated, contains('ACP error'));
    expect(translated, contains('boom'));
  });

  test(
    'refusal meta with an auth error maps to the not-logged-in sentinel',
    () {
      const translator = CodebuddyAcpTranslator();
      expect(
        translator.translateStopMeta(StopReason.refusal, const {
          'codebuddy.ai/errorMessage':
              '{"code":-32000,"message":"Authentication required"}',
        }),
        acpStopAuthRequired,
      );
      expect(
        translator.translateStopMeta(StopReason.refusal, const {
          'codebuddy.ai/errorMessage': '{"code":1,"message":"content policy"}',
        }),
        'content policy',
      );
      expect(
        translator.translateStopMeta(StopReason.endTurn, const {}),
        isNull,
      );
    },
  );

  test('refusal meta with a quota error surfaces the nested message', () {
    const translator = CodebuddyAcpTranslator();
    const message =
        'Quota exceeded: 429 您的使用量已超出频率限制，将在 2026-10-29 16:56:40 UTC+8 重置，'
        '您也可以切换其他模型继续使用。';
    expect(
      translator.translateStopMeta(StopReason.refusal, const {
        'codebuddy.ai/errorMessage':
            '{"code":-32003,"message":"$message","data":{"statusCode":429}}',
      }),
      message,
    );
  });

  test('refusal meta that is not JSON surfaces the raw string', () {
    const translator = CodebuddyAcpTranslator();
    expect(
      translator.translateStopMeta(StopReason.refusal, const {
        'codebuddy.ai/errorMessage': 'plain refusal text',
      }),
      'plain refusal text',
    );
  });

  test('reads the history-replay start/end markers from update meta', () {
    const translator = CodebuddyAcpTranslator();
    expect(
      translator.decodeHistoryReplayMarker(const {
        'codebuddy.ai/historyReplay': 'start',
      }),
      isTrue,
    );
    expect(
      translator.decodeHistoryReplayMarker(const {
        'codebuddy.ai/historyReplay': 'end',
      }),
      isFalse,
    );
    expect(translator.decodeHistoryReplayMarker(const {}), isNull);
    expect(
      translator.decodeHistoryReplayMarker(const {
        'codebuddy.ai/historyReplay': 'unknown',
      }),
      isNull,
    );
  });

  test('offers a background transcript source for the CLI transcript', () {
    const cap = CodebuddyAcpCapability();
    final source = cap.createBackgroundTranscriptSource(
      fs: InMemoryFilesystem(),
      sessionToolDir: '/runtime/codebuddy',
      sessionId: 'session-1',
    );
    expect(source, isA<CodebuddyAcpBackgroundTranscriptSource>());
  });
}
