import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot/services/cli/cli_executable_validator.dart';

void main() {
  test('returns null for bare executable name on PATH', () {
    try {
      final which = Process.runSync('which', ['true']);
      if (which.exitCode != 0) return;
    } on ProcessException {
      return;
    }

    expect(
      CliExecutableValidator.validateLaunch(
        executable: 'true',
        cliName: 'CLI',
        workingDirectory: Directory.current.path,
      ),
      isNull,
    );
  });

  test('reports bare name missing from PATH', () {
    final message = CliExecutableValidator.validateLaunch(
      executable: 'teampilot-definitely-missing-cli-name',
      cliName: 'CLI',
      workingDirectory: Directory.current.path,
    );
    expect(message, isNotNull);
    expect(message, contains('not found on PATH'));
  });

  test('reports missing absolute executable path with neutral fallback', () {
    const executable = '/tmp/teampilot-missing-claude-executable';
    final message = CliExecutableValidator.validateLaunch(
      executable: executable,
      cliName: 'CLI',
      workingDirectory: Directory.current.path,
    );
    expect(message, isNotNull);
    expect(message, contains('无法启动 CLI'));
    expect(message, contains(executable));
    expect(message, isNot(contains('无法启动 claude')));
    expect(message, isNot(contains('flashskyai')));
  });

  test('uses the resolved CLI display name instead of the basename', () {
    const executable = '/tmp/teampilot-missing-claude-executable';
    final message = CliExecutableValidator.validateLaunch(
      executable: executable,
      cliName: 'Claude Code',
      workingDirectory: Directory.current.path,
    );

    expect(message, isNotNull);
    expect(message, contains('无法启动 Claude Code'));
    expect(message, contains(executable));
    expect(message, isNot(contains('flashskyai CLI')));
  });

  test('reports missing working directory', () {
    final message = CliExecutableValidator.validateLaunch(
      executable: 'flashskyai',
      cliName: 'CLI',
      workingDirectory: '/tmp/teampilot-missing-working-directory',
    );
    expect(message, isNotNull);
    expect(message, contains('Working directory does not exist'));
  });
}
