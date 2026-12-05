import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Deterministic coverage for the Windows spawn-path adapter — the layer that
/// stops an unstartable bare name (npm `.cmd` shim, vendor binary outside
/// `PATH`) from reaching `CreateProcess` and failing as `Win32 error 2`.
void main() {
  const puppeteerPath = r'C:\Users\alice\AppData\Roaming\npm\qodercli.cmd';

  CliSpawnPath windowsPath(
    Set<String> existing, {
    Map<String, String>? environment,
  }) {
    return CliSpawnPath(
      isWindows: true,
      environment:
          environment ??
          const {
            'PATH': r'C:\Windows\System32;C:\Users\alice\AppData\Roaming\npm',
          },
      fileExists: existing.contains,
    );
  }

  group('posix', () {
    test('passes every name through untouched', () {
      const path = CliSpawnPath(isWindows: false, fileExists: _nothingExists);

      expect(path.tryResolve('claude'), 'claude');
      expect(
        path.tryResolve('/opt/homebrew/bin/claude'),
        '/opt/homebrew/bin/claude',
      );
      expect(path.resolve('anything'), 'anything');
    });
  });

  group('windows bare names', () {
    test('resolves an npm .cmd shim on PATH', () {
      expect(
        windowsPath({puppeteerPath}).tryResolve('qodercli'),
        puppeteerPath,
      );
    });

    test('prefers .exe over .cmd regardless of PATH entry order', () {
      const dir = r'C:\tools';
      final resolved = CliSpawnPath(
        isWindows: true,
        environment: const {'PATH': dir},
        fileExists: {r'C:\tools\claude.cmd', r'C:\tools\claude.exe'}.contains,
      ).tryResolve('claude');

      expect(resolved, r'C:\tools\claude.exe');
    });

    test('searches PATH directory-major', () {
      final resolved = CliSpawnPath(
        isWindows: true,
        environment: const {'PATH': r'C:\first;C:\second'},
        fileExists: {r'C:\second\claude.cmd'}.contains,
      ).tryResolve('claude');

      expect(resolved, r'C:\second\claude.cmd');
    });

    test('a name that already has a runnable extension is looked up as-is', () {
      final resolved = CliSpawnPath(
        isWindows: true,
        environment: const {'PATH': r'C:\npm'},
        fileExists: {r'C:\npm\claude.cmd'}.contains,
      ).tryResolve('claude.cmd');

      expect(resolved, r'C:\npm\claude.cmd');
    });

    test('quoted PATH entries are unwrapped (npm sets them on Windows)', () {
      final resolved = CliSpawnPath(
        isWindows: true,
        environment: const {'PATH': r'"C:\Program Files\node"'},
        fileExists: {r'C:\Program Files\node\claude.cmd'}.contains,
      ).tryResolve('claude');

      expect(resolved, r'C:\Program Files\node\claude.cmd');
    });

    test('an unresolvable name is null / a typed failure', () {
      final path = windowsPath({});

      expect(path.tryResolve('qodercli'), isNull);
      expect(
        () => path.resolve('qodercli'),
        throwsA(
          isA<CliExecutableNotFoundException>()
              .having((e) => e.executable, 'executable', 'qodercli')
              .having((e) => e.searched, 'searched', isNotEmpty),
        ),
      );
    });

    test('the failure message names the binary and the next step', () {
      try {
        windowsPath({}).resolve('qodercli');
        fail('expected a typed failure');
      } on CliExecutableNotFoundException catch (error) {
        expect(error.toString(), contains('qodercli'));
        expect(error.toString(), contains('Settings'));
      }
    });
  });

  group('windows explicit paths', () {
    test('appends the native sibling extension', () {
      final resolved = CliSpawnPath(
        isWindows: true,
        fileExists: {r'C:\npm\claude.cmd'}.contains,
      ).tryResolve(r'C:\npm\claude');

      expect(resolved, r'C:\npm\claude.cmd');
    });

    test('keeps an existing native path', () {
      final resolved = CliSpawnPath(
        isWindows: true,
        fileExists: {r'C:\tools\claude.exe'}.contains,
      ).tryResolve(r'C:\tools\claude.exe');

      expect(resolved, r'C:\tools\claude.exe');
    });

    test('a stale configured path is not spawnable', () {
      final path = CliSpawnPath(isWindows: true, fileExists: _nothingExists);

      expect(path.tryResolve(r'C:\old\claude.cmd'), isNull);
      expect(
        () => path.resolve(r'C:\old\claude.cmd'),
        throwsA(isA<CliExecutableNotFoundException>()),
      );
    });
  });

  group('spawn environment', () {
    test('a PATH-less overlay does not hide the real PATH', () {
      // Login PTYs pass a partial environment (HOME/config dir only) and rely on
      // the rest being inherited, so PATH must fall back to the process one.
      final inherited = Platform.environment['PATH'] ?? '';
      if (inherited.isEmpty) return;

      final resolved = CliSpawnPath(
        isWindows: true,
        environment: const {'HOME': r'C:\Users\alice\.teampilot'},
        fileExists: (path) => path.toLowerCase().endsWith(r'\claude.cmd'),
      ).tryResolve('claude');

      expect(resolved, isNotNull);
      expect(resolved!, endsWith(r'\claude.cmd'));
    });
  });

  test('the exception stays catchable as ProcessException', () {
    expect(CliExecutableNotFoundException('qodercli'), isA<ProcessException>());
    expect(
      CliExecutableNotFoundException('qodercli').toString(),
      contains('qodercli'),
    );
  });
}

bool _nothingExists(String _) => false;
