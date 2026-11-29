import 'package:flutter/foundation.dart';

import 'installer_types.dart';

/// Script dialect for one local installer step.
enum ScriptDialect { posix, powershell, cmd }

/// One install step expressed per script dialect.
///
/// [posix] is required; callers provide [powershell] / [cmd] only when the
/// install command differs on that platform. Use [PlatformScriptResolver] to
/// turn a value into a [CliInstallerCommand] for the selected terminal.
@immutable
final class PlatformScript {
  const PlatformScript({required this.posix, this.powershell, this.cmd});

  final String posix;
  final String? powershell;
  final String? cmd;
}

/// Why the resolver did not use the dialect the caller selected.
enum ScriptFallback { cmdToPowerShell, pwshToPowerShell, powershellToPwsh }

@immutable
final class ResolvedPlatformScript {
  const ResolvedPlatformScript({
    required this.command,
    required this.dialect,
    this.fallback,
  });

  final CliInstallerCommand command;
  final ScriptDialect dialect;
  final ScriptFallback? fallback;
}

/// The selected terminal has no compatible script body or launcher.
final class PlatformScriptUnavailable implements Exception {
  const PlatformScriptUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}
