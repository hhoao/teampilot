import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_antigravity/teampilot_agent_antigravity.dart';

void main() {
  test('uses the separate ACP server with the uid probe first', () {
    const cap = AntigravityAcpCapability();
    // The adapter ships as a Dart `.par` on Unix and a native `.exe` on Windows.
    final adapter = Platform.isWindows
        ? 'agy_acp_server.exe'
        : 'agy_acp_server.par';
    expect(cap.agentExecutable('/usr/bin/agy'), adapter);
    expect(cap.launchArgCandidates(adapter), [
      [adapter, '--uid='],
      [adapter],
    ]);
    expect(cap.forwardSessionNewMcpServers, isFalse);
    expect(cap.authenticateMethodId, isNull);
    expect(cap.startupTimeout, const Duration(seconds: 120));
    expect(cap.copyStyle, AcpCopyStyle.antigravityAdapter);
  });

  test('isolates HOME and passes the model env', () {
    const cap = AntigravityAcpCapability(model: 'gemini-3.8-flash-medium');
    final env = cap.buildEnvironment(
      sessionToolDir: '/runtime/sessions/s1/antigravity',
      workingDirectory: '/work',
      baseEnv: const {'PATH': '/bin'},
    );
    expect(env['HOME'], '/runtime/sessions/s1/antigravity/home');
    expect(env['USERPROFILE'], '/runtime/sessions/s1/antigravity/home');
    expect(env['GEMINI_HOME'], '/runtime/sessions/s1/antigravity/home/.gemini');
    expect(env['AGY_ACP_DEFAULT_MODEL'], 'gemini-3.8-flash-medium');
    expect(env['PATH'], '/bin');
  });

  test('always tries the empty uid form first', () {
    const cap = AntigravityAcpCapability();
    expect(cap.launchArgCandidates('server'), [
      ['server', '--uid='],
      ['server'],
    ]);
  });

  test('declares the modes the 1.4.3 adapter advertises', () {
    const cap = AntigravityAcpCapability();
    expect(cap, isA<AcpModeCatalogCapability>());
    expect(cap.declaredModes.map((mode) => mode.id), [
      'default',
      'auto_edit',
      'yolo',
    ]);
    expect(
      cap.declaredModes
          .where((mode) => mode.requiresFullAccess)
          .map((mode) => mode.id),
      ['yolo'],
    );
    expect(
      cap.declaredModes.every(
        (mode) => mode.nameKey.startsWith('antigravity.'),
      ),
      isTrue,
    );
  });

  test('a full-access seat defaults to yolo', () {
    const cap = AntigravityAcpCapability();
    expect(cap, isA<AcpPreferenceDefaultsCapability>());
    expect(cap.preferredAcpValues, {'mode': 'yolo'});
    expect(
      visibleAcpPreferenceDefaults(cap.preferredAcpValues, fullAccess: false),
      isEmpty,
      reason: 'an ask seat must keep prompting',
    );
  });
}
