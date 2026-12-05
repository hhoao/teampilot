import 'dart:io' show Platform;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../storage/home_storage.dart';

/// Builds [HostRunRequest] for provider credential CLIs on the home host.
class CredentialHostRequest {
  const CredentialHostRequest._();

  /// How the login child spells paths.
  ///
  /// WSL and SSH home planes run the CLI on a POSIX process plane. A native
  /// Windows host is `windows`; a `wsl.exe …` preference path runs inside WSL
  /// even when the storage mode is native.
  static PathDialect cliPathDialect(
    String preferencePath, {
    StorageBackendMode? modeOverride,
    required HomeStorage storage,
  }) {
    final mode = _resolvedMode(modeOverride, storage);
    if (mode == StorageBackendMode.wsl) return PathDialect.wsl;
    if (mode == StorageBackendMode.ssh) return PathDialect.posix;
    if (CliInvocation.fromExecutable(preferencePath).usesWsl) {
      return PathDialect.wsl;
    }
    return Platform.isWindows ? PathDialect.windows : PathDialect.posix;
  }

  static String hostExecutable(
    String preferencePath, {
    StorageBackendMode? modeOverride,
    required HomeStorage storage,
  }) {
    final invocation = CliInvocation.fromExecutable(preferencePath);
    if (!invocation.usesWsl) return invocation.executable;
    if (!_shouldUnwrapWsl(modeOverride, storage)) {
      return invocation.executable;
    }
    final linuxExecutable = _wslLinuxExecutable(invocation.prefixArgs);
    return linuxExecutable ?? preferencePath;
  }

  static List<String> hostArguments(
    String preferencePath,
    List<String> subcommand, {
    StorageBackendMode? modeOverride,
    required HomeStorage storage,
  }) {
    final invocation = CliInvocation.fromExecutable(preferencePath);
    if (!invocation.usesWsl) {
      return [...invocation.prefixArgs, ...subcommand];
    }
    if (!_shouldUnwrapWsl(modeOverride, storage)) {
      return [...invocation.prefixArgs, ...subcommand];
    }
    final linuxExecutable = _wslLinuxExecutable(invocation.prefixArgs);
    if (linuxExecutable == null) return subcommand;
    final index = invocation.prefixArgs.indexOf(linuxExecutable);
    final trailing = index < 0
        ? const <String>[]
        : invocation.prefixArgs.sublist(index + 1);
    return [...trailing, ...subcommand];
  }

  static HostRunRequest build({
    required String preferencePath,
    required List<String> subcommand,
    required Map<String, String> environment,
    required HomeStorage storage,
    StorageBackendMode? modeOverride,
  }) {
    return HostRunRequest(
      executable: hostExecutable(
        preferencePath,
        modeOverride: modeOverride,
        storage: storage,
      ),
      arguments: hostArguments(
        preferencePath,
        subcommand,
        modeOverride: modeOverride,
        storage: storage,
      ),
      environment: environment,
    );
  }

  static StorageBackendMode? _resolvedMode(
    StorageBackendMode? modeOverride,
    HomeStorage storage,
  ) {
    if (modeOverride != null) return modeOverride;
    return storage.context.mode;
  }

  /// Unwrap `wsl.exe … /linux/bin` only when the home starter is already WSL
  /// or SSH (POSIX host). On native Windows, keep `wsl.exe` so
  /// [LocalHostProcessStarter] launches WSL correctly.
  static bool _shouldUnwrapWsl(
    StorageBackendMode? modeOverride,
    HomeStorage storage,
  ) {
    final mode = _resolvedMode(modeOverride, storage);
    return mode == StorageBackendMode.wsl || mode == StorageBackendMode.ssh;
  }

  static String? _wslLinuxExecutable(List<String> prefixArgs) {
    for (final arg in prefixArgs.reversed) {
      if (arg.startsWith('/')) return arg;
    }
    return prefixArgs.isEmpty ? null : prefixArgs.last;
  }
}
