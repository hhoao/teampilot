import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

import '../host/host_executable_locator.dart';
import '../host/host_execution_environment.dart';
import '../host/host_login_shell_lookup.dart';

typedef ProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      Encoding? stdoutEncoding,
      Encoding? stderrEncoding,
    });

Future<ProcessResult> cliToolDefaultProcessRun(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
  Encoding? stdoutEncoding,
  Encoding? stderrEncoding,
}) {
  return Process.run(
    executable,
    arguments,
    environment: environment,
    stdoutEncoding: stdoutEncoding ?? systemEncoding,
    stderrEncoding: stderrEncoding ?? systemEncoding,
  );
}

/// Resolves a CLI executable on PATH, with login-shell fallback for GUI
/// launches that start with a sparse environment.
class CliToolLocator {
  const CliToolLocator(
    this.executableName, {
    this.logger = const NoopAgentLogger(),
  });

  final String executableName;
  final AgentLogger logger;

  String get lookupCommand =>
      HostLoginShellLookup.commandForExecutable(executableName);

  /// macOS `/usr/bin/git` is an Xcode shim that invokes `xcrun` and fails in
  /// App Sandbox; prefer a real git binary when present.
  static const _macOsGitCandidates = [
    '/opt/homebrew/bin/git',
    '/usr/local/bin/git',
    '/Library/Developer/CommandLineTools/usr/bin/git',
  ];

  static List<String> _macOsCursorAgentCandidates() {
    if (!Platform.isMacOS) return const [];
    final home = Platform.environment['HOME']?.trim() ?? '';
    if (home.isEmpty) return const [];
    return [wellKnownLocalBinPath('cursor-agent')].whereType<String>().toList();
  }

  /// Per-user shim directory an installer writes into without touching PATH:
  /// `$HOME/.local/bin` (POSIX) and `%USERPROFILE%\.local\bin` (Windows).
  static String? wellKnownLocalBinPath(String executableName) {
    final home = _homeDirectory();
    if (home == null) return null;
    final candidate = p.join(home, '.local', 'bin', executableName);
    return File(candidate).existsSync() ? candidate : null;
  }

  static String? _homeDirectory() {
    for (final key in const ['HOME', 'USERPROFILE']) {
      final value = Platform.environment[key]?.trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  Future<String?> locate({
    ProcessRunner runner = cliToolDefaultProcessRun,
    bool? isWindowsOverride,
    bool includeShellFallback = true,
  }) async {
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    if (!isWindows && Platform.isMacOS && executableName == 'git') {
      final direct = await _locateMacOsGit(runner);
      if (direct != null) return direct;
    }
    if (!isWindows && Platform.isMacOS && executableName == 'cursor-agent') {
      final direct = await _locateMacOsCursorAgent(runner);
      if (direct != null) return direct;
    }
    final hostLocator = _hostLocator(isWindows);
    final cmd = hostLocator.whichCommand;
    try {
      final result = await runner(cmd, [executableName]);
      if (result.exitCode == 0) {
        final located = HostExecutableLocator.parsePathLookupOutput(
          result.stdout,
          isWindows: isWindows,
        );
        if (located != null) return located;
      }
      if (!includeShellFallback) return null;
      return await _locateWithShellFallback(runner, isWindows: isWindows);
    } on ProcessException catch (error, stackTrace) {
      logger.warning(
        'Failed to locate $executableName: $error',
        stackTrace: stackTrace,
      );
      if (!includeShellFallback) return null;
      return await _locateWithShellFallback(runner, isWindows: isWindows);
    } on Object catch (error, stackTrace) {
      logger.warning(
        'Failed to locate $executableName: $error',
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<String?> _locateMacOsGit(ProcessRunner runner) async {
    for (final path in _macOsGitCandidates) {
      if (!File(path).existsSync()) continue;
      try {
        final result = await runner(path, ['--version']);
        if (result.exitCode == 0) return path;
      } on Object {
        continue;
      }
    }
    return null;
  }

  Future<String?> _locateMacOsCursorAgent(ProcessRunner runner) async {
    for (final path in _macOsCursorAgentCandidates()) {
      if (!File(path).existsSync()) continue;
      try {
        final result = await runner(path, ['--version']);
        if (result.exitCode == 0) return path;
      } on Object {
        continue;
      }
    }
    return null;
  }

  Future<String?> _locateWithShellFallback(
    ProcessRunner runner, {
    required bool isWindows,
  }) async {
    if (isWindows) {
      // A native per-user shim beats a `wsl.exe` path that only resolves inside
      // the distro.
      return wellKnownLocalBinPath(executableName) ??
          await _locateInWsl(runner);
    }
    final shellLocated = await _locateInLoginShell(runner);
    if (shellLocated != null) return shellLocated;
    return wellKnownLocalBinPath(executableName);
  }

  Future<String?> _locateInLoginShell(ProcessRunner runner) =>
      HostLoginShellLookup.locateViaLoginShells(
        runner: runner,
        innerCommand: lookupCommand,
      );

  Future<String?> _locateInWsl(ProcessRunner runner) async {
    final located = await HostLoginShellLookup.locateViaWsl(
      runner: runner,
      innerCommand: lookupCommand,
      pickLine: (line) {
        if (line.startsWith('/') && line.contains(executableName)) {
          return line;
        }
        return null;
      },
    );
    if (located == null) return null;
    return 'wsl.exe $located';
  }

  static List<String> parseStdoutLines(Object? stdoutValue) =>
      HostExecutableLocator.parseStdoutLines(stdoutValue);

  static String? parseFirstStdoutLine(Object? stdoutValue) =>
      HostExecutableLocator.parseFirstStdoutLine(stdoutValue);

  static String? parsePathLookupOutput(
    Object? stdoutValue, {
    required bool isWindows,
  }) => HostExecutableLocator.parsePathLookupOutput(
    stdoutValue,
    isWindows: isWindows,
  );

  static String? preferWindowsNativeExecutable(List<String> candidates) =>
      HostExecutableLocator.preferWindowsNativeExecutable(candidates);

  static HostExecutableLocator _hostLocator(bool isWindows) {
    return HostExecutableLocator(
      HostExecutionEnvironment.resolve(isWindowsHost: isWindows),
    );
  }

  /// Normalizes npm/global shims and other extensionless paths for PTY spawn.
  ///
  /// Throws [CliExecutableNotFoundException] when the name cannot be started on
  /// this host (see [CliSpawnPath]).
  static String resolveSpawnExecutable(
    String executable, {
    Map<String, String>? environment,
  }) => resolveCliSpawnExecutable(executable, environment: environment);

  /// Non-throwing [resolveSpawnExecutable].
  static String? tryResolveSpawnExecutable(
    String executable, {
    Map<String, String>? environment,
  }) => tryResolveCliSpawnExecutable(executable, environment: environment);
}
