import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_codebuddy/teampilot_agent_codebuddy.dart';

void main() {
  const home = r'C:\Users\u\.teampilot\login\codebuddy';
  const configDir = r'C:\Users\u\.teampilot\login\codebuddy\config';

  test('drops the forced headless bundle switches inherited from the host', () {
    final env = codebuddyLoginEnvironment(
      home: home,
      configDir: configDir,
      isWindows: true,
      baseEnvironment: const {
        'Path': r'C:\Windows',
        'CODEBUDDY_FORCE_HEADLESS_BUNDLE': '1',
        'CODEBUDDY_FORCE_LITE_WB_BUNDLE': '1',
        // Not a bundle switch: the region switch must survive, otherwise the
        // login lands on the other CodeBuddy environment.
        'CODEBUDDY_INTERNET_ENVIRONMENT': 'internal',
        'CODEBUDDY_SESSION_ID': 'session-1',
      },
    );

    expect(env.containsKey('CODEBUDDY_FORCE_HEADLESS_BUNDLE'), isFalse);
    expect(env.containsKey('CODEBUDDY_FORCE_LITE_WB_BUNDLE'), isFalse);
    expect(env['Path'], r'C:\Windows');
    expect(env['CODEBUDDY_INTERNET_ENVIRONMENT'], 'internal');
    expect(env['CODEBUDDY_SESSION_ID'], 'session-1');
  });

  test('strips the switches whatever their casing', () {
    final env = codebuddyLoginEnvironment(
      home: home,
      configDir: configDir,
      isWindows: true,
      baseEnvironment: const {
        'codebuddy_force_headless_bundle': '1',
        'CodeBuddy_Force_Lite_Wb_Bundle': '1',
      },
    );

    expect(
      env.keys.map((key) => key.toUpperCase()),
      isNot(contains('CODEBUDDY_FORCE_HEADLESS_BUNDLE')),
    );
    expect(
      env.keys.map((key) => key.toUpperCase()),
      isNot(contains('CODEBUDDY_FORCE_LITE_WB_BUNDLE')),
    );
  });

  test('isolates the login home, config dir and terminal hints', () {
    final env = codebuddyLoginEnvironment(
      home: home,
      configDir: configDir,
      isWindows: true,
      baseEnvironment: const {
        'HOME': r'C:\Users\u',
        'USERPROFILE': r'C:\Users\u',
      },
    );

    expect(env['HOME'], home);
    expect(env['USERPROFILE'], home);
    expect(env['CODEBUDDY_CONFIG_DIR'], configDir);
    expect(env['TERM'], 'xterm-256color');
    expect(env['COLORTERM'], 'truecolor');
  });

  test('leaves USERPROFILE untouched off Windows', () {
    final env = codebuddyLoginEnvironment(
      home: '/home/u/.teampilot/login/codebuddy',
      configDir: '/home/u/.teampilot/login/codebuddy/config',
      isWindows: false,
      baseEnvironment: const {'HOME': '/home/u', 'USERPROFILE': 'unused'},
    );

    expect(env['HOME'], '/home/u/.teampilot/login/codebuddy');
    expect(env['USERPROFILE'], 'unused');
  });
}
