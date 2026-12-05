import 'package:acpd/acpd.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_copilot/src/acp.dart';

void main() {
  test('launch args are copilot --acp --stdio', () {
    const cap = CopilotAcpCapability();
    expect(
      cap.agentExecutable('/usr/local/bin/copilot'),
      '/usr/local/bin/copilot',
    );
    expect(cap.launchArgCandidates('/usr/local/bin/copilot'), [
      ['/usr/local/bin/copilot', '--acp', '--stdio'],
    ]);
    expect(cap.startupTimeout, const Duration(seconds: 45));
    expect(cap.supportsInPlaceSessionLoad, isTrue);
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.sessionNewMeta(const {}), isEmpty);
    expect(cap.agentStatusEnvironment, isEmpty);
  });

  test('buildEnvironment sets COPILOT_HOME and keeps base env', () {
    const cap = CopilotAcpCapability();
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/sessions/s1/copilot',
      workingDirectory: '/work',
      baseEnv: const {'HOME': '/home/me', 'GH_TOKEN': 'kept'},
    );
    expect(env['COPILOT_HOME'], '/runtime/sessions/s1/copilot');
    expect(env['COPILOT_HOOK_ALLOW_LOCALHOST'], '1');
    expect(env['HOME'], '/home/me');
    expect(env['GH_TOKEN'], 'kept');
    expect(env.containsKey('COPILOT_MODEL'), isFalse);
  });

  test('does not call authenticate', () async {
    const cap = CopilotAcpCapability();
    expect(cap.authenticateMethodId, isNull);
    expect(await cap.resolveAuthenticateMethodId({'HOME': '/x'}), isNull);
  });

  test('translator advertises --acp and no private client methods', () {
    const cap = CopilotAcpCapability();
    expect(cap.translator, isA<CopilotAcpTranslator>());
    expect(cap.translator.flagCandidates, const ['--acp']);
    expect(cap.translator.blockingClientMethods, isEmpty);
    expect(cap.translator.notificationClientMethods, isEmpty);
  });

  test('maps auth_required to the not-logged-in sentinel', () {
    const translator = CopilotAcpTranslator();
    expect(
      translator.translateStopError(
        RpcError(
          code: ErrorCode.authRequired.code,
          message: 'Authentication required',
        ),
        suppressAbort: true,
      ),
      acpStopAuthRequired,
    );
    final other = translator.translateStopError(
      RpcError(code: ErrorCode.internalError.code, message: 'boom'),
      suppressAbort: true,
    );
    expect(other, contains('ACP error'));
    expect(other, contains('boom'));
    expect(other, isNot(acpStopAuthRequired));
  });

  test('usage log marker is constructible', () {
    expect(const CopilotAcpUsageLog(), isA<AcpUsageLogCapability>());
  });
}
