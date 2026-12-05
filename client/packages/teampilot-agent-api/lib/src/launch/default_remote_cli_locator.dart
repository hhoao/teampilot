import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../host/host_executable_locator.dart';

/// Default probe: optional [extraWellKnownProbes] first, then `command -v`,
/// then bash/zsh login shells so the remote PATH matches an interactive
/// terminal. Parameterized by the CLI's [executableName].
final class DefaultRemoteCliLocator {
  const DefaultRemoteCliLocator(
    this.executableName, {
    this.extraWellKnownProbes = const [],
    this.logger = const NoopAgentLogger(),
  });

  final String executableName;

  /// Tried before `command -v` (official install dirs that beat PATH).
  final List<String> extraWellKnownProbes;

  final AgentLogger logger;

  Future<String?> locate(SshCommandRunner run) async {
    final failures = _ProbeFailures(logger);
    for (final extra in extraWellKnownProbes) {
      final located = await _tryCommand(run, extra, failures);
      if (located != null) return located;
    }
    final probe = 'command -v $executableName';
    final direct = await _tryCommand(run, probe, failures);
    if (direct != null) return direct;
    for (final shell in const ['bash', 'zsh']) {
      for (final flags in const ['-ilc', '-lc']) {
        final located = await _tryCommand(
          run,
          '$shell $flags \'$probe\'',
          failures,
        );
        if (located != null) return located;
      }
    }
    final localBin = await _tryCommand(
      run,
      _wellKnownLocalBinProbe(executableName),
      failures,
    );
    if (localBin != null) return localBin;
    final termux = await _tryCommand(
      run,
      _termuxPrefixBinProbe(executableName),
      failures,
    );
    if (termux != null) return termux;
    // Individual probe exceptions are expected when the CLI is missing or the
    // remote refuses exec; collapse them into one line so a discovery pass over
    // many CLIs does not flood the log with identical stack traces.
    failures.logSummary(executableName);
    return null;
  }

  /// TeamPilot remote npm installs default to prefix `~/.local` → `~/.local/bin`.
  static String _wellKnownLocalBinProbe(String executableName) =>
      'sh -c \'test -x "\$HOME/.local/bin/$executableName" && '
      'printf "%s\\n" "\$HOME/.local/bin/$executableName"\'';

  /// Termux packages live under `$PREFIX/bin` (often missing from sparse SSH PATH).
  static String _termuxPrefixBinProbe(String executableName) =>
      'sh -c \''
      'export PATH="\${PREFIX:+\$PREFIX/bin:}\$PATH"; '
      'if [ -z "\${PREFIX:-}" ] && [ -d /data/data/com.termux/files/usr/bin ]; then '
      'export PATH="/data/data/com.termux/files/usr/bin:\$PATH"; fi; '
      'command -v $executableName'
      '\'';

  static Future<String?> _tryCommand(
    SshCommandRunner run,
    String command,
    _ProbeFailures failures,
  ) async {
    try {
      final result = await run(command);
      if (result.exitCode != 0) return null;
      return HostExecutableLocator.parseFirstStdoutLine(result.stdout);
    } on Object catch (error, stackTrace) {
      failures.record(error, stackTrace);
      return null;
    }
  }
}

/// Aggregates probe exceptions for one [DefaultRemoteCliLocator.locate] pass so
/// the whole lookup emits a single warning instead of one per failed command.
class _ProbeFailures {
  _ProbeFailures(this.logger);

  final AgentLogger logger;
  int _count = 0;
  Object? _firstError;
  StackTrace? _firstStackTrace;

  void record(Object error, StackTrace stackTrace) {
    _count++;
    _firstError ??= error;
    _firstStackTrace ??= stackTrace;
  }

  void logSummary(String executableName) {
    if (_count == 0) return;
    logger.warning(
      'Remote CLI lookup failed for "$executableName" after '
      '$_count probe(s), first: $_firstError',
      error: _firstError,
      stackTrace: _firstStackTrace,
    );
  }
}
