import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

void main() {
  test('launchArgCandidates is `qodercli --acp`', () {
    const cap = QoderAcpCapability();
    expect(cap.launchArgCandidates('/usr/bin/qodercli'), [
      ['/usr/bin/qodercli', '--acp'],
    ]);
  });

  test('isolates QODER_CONFIG_DIR and keeps base env', () {
    const cap = QoderAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/sessions/s1/qoder',
      workingDirectory: '/work',
      baseEnv: const {'HOME': '/home/me'},
    );
    expect(env['QODER_CONFIG_DIR'], '/runtime/sessions/s1/qoder');
    expect(env['QODER_EXPOSE_TOKEN_USAGE'], '1');
    expect(env['HOME'], '/home/me');
  });

  test('never calls authenticate', () async {
    const cap = QoderAcpCapability();
    expect(cap.authenticateMethodId, isNull);
    expect(await cap.resolveAuthenticateMethodId({'HOME': '/x'}), isNull);
  });

  test('MCP is config-only', () {
    const cap = QoderAcpCapability();
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.sessionNewMeta(const {}), isEmpty);
  });

  test('declares no in-place session/load support', () {
    const cap = QoderAcpCapability();
    expect(cap.supportsInPlaceSessionLoad, isFalse);
  });

  test('auth-required refusal maps to the sign-in sentinel', () {
    const translator = QoderAcpTranslator();
    expect(
      translator.translateStopMeta(StopReason.refusal, const {
        'qoder.ai/errorMessage': '-32000 Authentication required',
      }),
      acpStopAuthRequired,
    );
  });

  test('stop meta is only consulted for prompt-turn refusals', () {
    const translator = QoderAcpTranslator();
    expect(
      translator.translateStopMeta(StopReason.endTurn, const {
        'qoder.ai/errorMessage': 'quota exceeded',
      }),
      isNull,
      reason: 'a normal end_turn must keep its plain stop reason',
    );
  });

  test('auth-required RPC maps to the sign-in sentinel', () {
    const translator = QoderAcpTranslator();
    expect(
      translator.translateStopError(
        RpcError(
          code: ErrorCode.authRequired.code,
          message: 'Authentication required',
        ),
        suppressAbort: false,
      ),
      acpStopAuthRequired,
    );
  });

  test('declares the modes qodercli --acp advertises', () {
    const cap = QoderAcpCapability();
    expect(cap, isA<AcpModeCatalogCapability>());
    // Qoder CLI 1.1.x reports the bypass entry as `yolo` (display name
    // "Bypass Permissions"), not Claude's `bypassPermissions`; a mismatch is
    // dropped by the runtime and the seat falls back to `default`.
    expect(cap.declaredModes.map((mode) => mode.id), [
      'default',
      'acceptEdits',
      'auto',
      'dontAsk',
      'yolo',
    ]);
    expect(
      cap.declaredModes
          .where((mode) => mode.requiresFullAccess)
          .map((mode) => mode.id),
      ['yolo'],
    );
    expect(
      cap.declaredModes.every((mode) => mode.nameKey.startsWith('qoder.')),
      isTrue,
    );
  });

  test('a full-access seat defaults to the bypass mode', () {
    const cap = QoderAcpCapability();
    expect(cap, isA<AcpPreferenceDefaultsCapability>());
    expect(cap.preferredAcpValues, {'mode': 'yolo'});
    expect(
      visibleAcpPreferenceDefaults(cap.preferredAcpValues, fullAccess: false),
      isEmpty,
      reason: 'an ask seat must keep prompting',
    );
  });
}
