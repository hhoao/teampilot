import 'storage_backend_mode.dart';
import 'dart:io' show Platform;

import 'package:teampilot_agent_contracts/teampilot_agent_contracts.dart'
    show PathAddressing, PathDialect, PathProjection;

import 'host_interactive_shell_kind.dart';
import 'host_script_dialect.dart';
import 'host_script_runner.dart';

/// Resolved host context for script dialect and executable lookup.
final class HostExecutionEnvironment {
  const HostExecutionEnvironment({
    required this.dialect,
    required this.isWindowsHost,
    required this.storageMode,
    this.configuredShell = '',
  });

  final HostScriptDialect dialect;
  final bool isWindowsHost;
  final StorageBackendMode storageMode;

  /// The shell the user picked for terminals and CLI launches (empty = Auto).
  ///
  /// It decides the *process dialect*, not the script dialect alone: on a
  /// Windows host with Git Bash the files live on NTFS (addressing `windows`)
  /// while every path a child process sees is spelled `/c/...` (dialect `msys`).
  final String configuredShell;

  bool get usesPosixExecution => dialect == HostScriptDialect.bash;

  /// How a process on this host must spell paths.
  ///
  /// This is the second axis. Addressing answers "where are the bytes"; this
  /// answers "how does the child process name them". A Windows host has three
  /// answers depending on what runs the CLI, which is why neither
  /// [PathAddressing] alone nor a `useWslPaths` boolean can describe it.
  PathDialect get pathDialect {
    if (!isWindowsHost) return PathDialect.posix;
    switch (storageMode) {
      case StorageBackendMode.wsl:
        return PathDialect.wsl;
      case StorageBackendMode.ssh:
        return PathDialect.posix;
      case StorageBackendMode.native:
        return _isPosixShell(configuredShell)
            ? PathDialect.msys
            : PathDialect.windows;
    }
  }

  /// How this host addresses bytes.
  PathAddressing get addressing =>
      isWindowsHost ? PathAddressing.windows : PathAddressing.posix;

  /// Spells [path] (addressed by this host) the way its processes expect it.
  String spellPath(String path) =>
      PathProjection.spell(path, addressing: addressing, dialect: pathDialect);

  HostScriptRunner get scriptRunner => HostScriptRunner(this);

  /// Windows native app data → PowerShell; WSL / Linux / macOS / SSH → bash.
  ///
  /// [storageMode] selects the storage plane the environment targets; when
  /// omitted it defaults to [StorageBackendMode.native] (no storage bound —
  /// callers with a home plane should pass its mode explicitly).
  static HostExecutionEnvironment resolve({
    bool? isWindowsHost,
    StorageBackendMode? storageMode,
    bool forceRemoteUnix = false,
    String? configuredShell,
  }) {
    final windows = isWindowsHost ?? Platform.isWindows;
    final mode = storageMode ?? StorageBackendMode.native;

    final dialect = _resolveDialect(
      isWindowsHost: windows,
      storageMode: mode,
      forceRemoteUnix: forceRemoteUnix,
      configuredShell: configuredShell,
    );

    return HostExecutionEnvironment(
      dialect: dialect,
      isWindowsHost: windows,
      storageMode: mode,
      configuredShell: configuredShell?.trim() ?? '',
    );
  }

  /// Script dialect for the target plane.
  ///
  /// The user's configured shell is consulted before falling back to the
  /// Windows default: a Windows machine whose terminal is Git Bash must not get
  /// `.ps1` hooks and `-File` command strings.
  static HostScriptDialect _resolveDialect({
    required bool isWindowsHost,
    required StorageBackendMode storageMode,
    required bool forceRemoteUnix,
    String? configuredShell,
  }) {
    if (forceRemoteUnix) return HostScriptDialect.bash;
    if (!isWindowsHost) return HostScriptDialect.bash;
    if (storageMode == StorageBackendMode.wsl) return HostScriptDialect.bash;
    if (storageMode == StorageBackendMode.ssh) return HostScriptDialect.bash;
    if (_isPosixShell(configuredShell)) return HostScriptDialect.bash;
    return HostScriptDialect.powershell;
  }

  static bool _isPosixShell(String? executable) {
    final trimmed = executable?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    return switch (HostInteractiveShellKind.fromExecutable(trimmed)) {
      HostInteractiveShellKind.bash ||
      HostInteractiveShellKind.zsh ||
      HostInteractiveShellKind.fish => true,
      _ => false,
    };
  }
}
