import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_cursor/teampilot_agent_cursor.dart';

void main() {
  group('CursorLaunchEnvironment', () {
    test(
      'forMixed sets HOME and USERPROFILE to same path on a posix dialect',
      () {
        const homeRoot = '/fake/home';

        final env = CursorLaunchEnvironment.forMixed(
          homeRoot: homeRoot,
          dialect: PathDialect.posix,
        );

        expect(env['HOME'], homeRoot);
        expect(env['USERPROFILE'], homeRoot);
        expect(
          env[CursorLaunchEnvironment.credentialStoreEnvKey],
          CursorLaunchEnvironment.credentialStoreFile,
        );
      },
    );

    test('posix home pins XDG_CONFIG_HOME inside the isolated home', () {
      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: '/fake/home',
        dialect: PathDialect.posix,
      );
      expect(env['XDG_CONFIG_HOME'], '/fake/home/.config');
      expect(env.containsKey('APPDATA'), isFalse);
    });

    test('windows home pins APPDATA inside the isolated home', () {
      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: r'C:\tp\providers\cursor\work\home',
        dialect: PathDialect.windows,
      );
      // HOME is forward-slashed for the CLI, but APPDATA keeps Windows style.
      expect(env['HOME'], 'C:/tp/providers/cursor/work/home');
      expect(env['USERPROFILE'], 'C:/tp/providers/cursor/work/home');
      expect(
        env['APPDATA'],
        p.windows.join(
          r'C:\tp\providers\cursor\work\home',
          'AppData',
          'Roaming',
        ),
      );
      expect(env.containsKey('XDG_CONFIG_HOME'), isFalse);
    });

    test('WSL home pins XDG_CONFIG_HOME with the WSL path', () {
      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: r'C:\tp\providers\cursor\work\home',
        dialect: PathDialect.wsl,
      );
      expect(
        env['XDG_CONFIG_HOME'],
        '/mnt/c/tp/providers/cursor/work/home/.config',
      );
      expect(env.containsKey('APPDATA'), isFalse);
    });

    test('MSYS home pins XDG_CONFIG_HOME with the Git Bash path', () {
      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: r'C:\tp\providers\cursor\work\home',
        dialect: PathDialect.msys,
      );
      expect(
        env['XDG_CONFIG_HOME'],
        '/c/tp/providers/cursor/work/home/.config',
      );
      expect(env.containsKey('APPDATA'), isFalse);
    });

    test('a posix home under WSL keeps its spelling', () {
      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: '/home/tp/.cursor',
        dialect: PathDialect.wsl,
      );
      expect(env['HOME'], '/home/tp/.cursor');
      expect(env['XDG_CONFIG_HOME'], '/home/tp/.cursor/.config');
    });

    test('forMixed pins CURSOR_CONFIG_DIR when cursorConfigDir is given', () {
      const homeRoot = '/fake/home';
      const cursorConfigDir = '/fake/home/.cursor';

      final env = CursorLaunchEnvironment.forMixed(
        homeRoot: homeRoot,
        dialect: PathDialect.posix,
        cursorConfigDir: cursorConfigDir,
      );

      expect(env['CURSOR_CONFIG_DIR'], cursorConfigDir);
    });

    test(
      'forStandalone HOME-isolates and sets CURSOR_CONFIG_DIR to .cursor',
      () {
        const homeRoot = '/fake/home';
        const cursorConfigDir = '/fake/home/.cursor';

        final env = CursorLaunchEnvironment.forStandalone(
          homeRoot: homeRoot,
          cursorConfigDir: cursorConfigDir,
        );

        expect(env['HOME'], homeRoot);
        expect(env['USERPROFILE'], homeRoot);
        expect(env['CURSOR_CONFIG_DIR'], cursorConfigDir);
        expect(env['XDG_CONFIG_HOME'], '/fake/home/.config');
        expect(
          env[CursorLaunchEnvironment.credentialStoreEnvKey],
          CursorLaunchEnvironment.credentialStoreFile,
        );
      },
    );
  });
}
