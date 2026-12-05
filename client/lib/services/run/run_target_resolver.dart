import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/workspace_folder.dart';
import '../chat/launch/connect/launch_command_builder.dart';
import '../storage/work_target_canonicalizer.dart';
import 'launch_variable_expander.dart';

/// Path style for a run target's machine — how a `cwd` must be spelled inside
/// the process/terminal on that target.
p.Style pathStyleForTarget(RuntimeTarget target) => switch (target.kind) {
  RuntimeKind.wsl || RuntimeKind.ssh || RuntimeKind.termux => p.Style.posix,
  RuntimeKind.local => Platform.isWindows ? p.Style.windows : p.Style.posix,
};

/// How a process on [target]'s machine spells paths.
///
/// A WSL target is reached through `wsl.exe`, so the host spawns a POSIX child;
/// SSH/Termux are POSIX hosts. A local target is whatever this machine is.
PathDialect pathDialectForTarget(RuntimeTarget target) => switch (target.kind) {
  RuntimeKind.wsl => PathDialect.wsl,
  RuntimeKind.ssh || RuntimeKind.termux => PathDialect.posix,
  RuntimeKind.local =>
    Platform.isWindows ? PathDialect.windows : PathDialect.posix,
};

/// Resolved cwd and runtime target for a run configuration's owning folder.
@immutable
class RunTargetPlan {
  const RunTargetPlan({
    required this.workingDirectory,
    required this.runtimeTarget,
    required this.targetId,
    required this.dialect,
  });

  /// Target-native working directory (POSIX path on WSL/SSH), expanded and
  /// re-spelled in [pathStyle].
  final String workingDirectory;

  final RuntimeTarget runtimeTarget;
  final String targetId;

  /// How the target's process spells paths.
  final PathDialect dialect;

  /// Path style of [runtimeTarget]'s machine.
  p.Style get pathStyle => pathStyleForTarget(runtimeTarget);

  /// CreateProcess cwd for local/`wsl.exe` spawn (may differ on Windows+WSL).
  String get hostProcessWorkingDirectory =>
      LaunchCommandBuilder.workingDirectoryForProcess(
        workingDirectory,
        dialect: dialect,
      );
}

/// Maps an owning [WorkspaceFolder] to a process/adapter execution plan.
class RunTargetResolver {
  RunTargetResolver({RuntimeTarget Function()? homeTarget})
    : _homeTarget = homeTarget ?? (() => RuntimeTarget.local());

  final RuntimeTarget Function() _homeTarget;

  /// Resolves [owner]'s execution target without expanding a cwd.
  RuntimeTarget targetFor(WorkspaceFolder owner) =>
      WorkTargetCanonicalizer.resolve(owner.targetId, home: _homeTarget());

  RunTargetPlan resolve({
    required WorkspaceFolder owner,
    String? cwd,
    Map<String, String> env = const {},
  }) {
    final resolved = WorkTargetCanonicalizer.resolve(
      owner.targetId,
      home: _homeTarget(),
    );
    final expandedCwd = _expandedCwd(
      owner: owner,
      cwd: cwd,
      env: env,
      target: resolved,
    );
    return RunTargetPlan(
      workingDirectory: expandedCwd,
      runtimeTarget: resolved,
      targetId: resolved.id,
      dialect: pathDialectForTarget(resolved),
    );
  }

  String _expandedCwd({
    required WorkspaceFolder owner,
    String? cwd,
    required Map<String, String> env,
    required RuntimeTarget target,
  }) {
    final raw = cwd?.trim();
    if (raw == null || raw.isEmpty) {
      return owner.path;
    }
    return LaunchVariableExpander.expandPath(
      raw,
      workspaceFolder: owner.path,
      env: env,
      style: pathStyleForTarget(target),
    );
  }
}
