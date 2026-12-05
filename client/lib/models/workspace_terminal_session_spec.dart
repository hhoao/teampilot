import 'package:flutter/foundation.dart';

import '../services/storage/work_target_canonicalizer.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'workspace_folder.dart';
import 'workspace_topology.dart';

/// What machine and shell a workspace-terminal tab runs on (not agent CLIs).
@immutable
sealed class WorkspaceTerminalSessionSpec {
  const WorkspaceTerminalSessionSpec();

  /// Stable key for tab title de-duplication (`Local`, `user@host`, …).
  String get titleBaseKey;

  bool get isLocalControlPlane => switch (this) {
    WorkspaceTerminalLocalSpec() => true,
    _ => false,
  };
}

/// Interactive shell on the TeamPilot host (local PTY / Windows COMSPEC).
@immutable
final class WorkspaceTerminalLocalSpec extends WorkspaceTerminalSessionSpec {
  const WorkspaceTerminalLocalSpec(this.shellPath);

  final String shellPath;

  @override
  String get titleBaseKey => 'local:${shellPath.trim()}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceTerminalLocalSpec && shellPath == other.shellPath;

  @override
  int get hashCode => shellPath.hashCode;
}

/// Shell on a workspace folder target (`local` / `ssh:*` / `wsl:*`).
@immutable
final class WorkspaceTerminalWorkspaceTargetSpec
    extends WorkspaceTerminalSessionSpec {
  const WorkspaceTerminalWorkspaceTargetSpec(this.targetId);

  final String targetId;

  @override
  String get titleBaseKey => 'target:${targetId.trim()}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceTerminalWorkspaceTargetSpec &&
          targetId == other.targetId;

  @override
  int get hashCode => targetId.hashCode;
}

/// Ad-hoc SSH session via a saved profile (may differ from workspace folders).
@immutable
final class WorkspaceTerminalSshProfileSpec
    extends WorkspaceTerminalSessionSpec {
  const WorkspaceTerminalSshProfileSpec(this.profileId);

  final String profileId;

  @override
  String get titleBaseKey => 'ssh-profile:${profileId.trim()}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkspaceTerminalSshProfileSpec && profileId == other.profileId;

  @override
  int get hashCode => profileId.hashCode;
}

/// Default spec for [cwd] against [folders] (follows active work-plane).
WorkspaceTerminalSessionSpec defaultSessionSpecFor({
  required String cwd,
  required List<WorkspaceFolder> folders,
  required String fallbackLocalShell,
  required RuntimeTarget home,
  required bool usesPosixPaths,
}) {
  final rawId =
      targetIdForFolderPaths(
        folders,
        [cwd],
        usesPosixPaths: usesPosixPaths,
        matchSubpaths: true,
      ) ??
      (folders.isNotEmpty
          ? folders.first.targetId
          : WorkspaceFolder.localTargetId);
  final resolved = WorkTargetCanonicalizer.resolve(rawId, home: home);
  if (resolved.kind == RuntimeKind.local) {
    return WorkspaceTerminalLocalSpec(fallbackLocalShell);
  }
  return WorkspaceTerminalWorkspaceTargetSpec(resolved.id);
}

RuntimeTarget runtimeTargetForWorkspaceShellSpec(
  WorkspaceTerminalSessionSpec spec, {
  required RuntimeTarget home,
}) => switch (spec) {
  WorkspaceTerminalLocalSpec() => WorkTargetCanonicalizer.resolve(
    WorkspaceFolder.localTargetId,
    home: home,
  ),
  WorkspaceTerminalWorkspaceTargetSpec(:final targetId) =>
    WorkTargetCanonicalizer.resolve(targetId, home: home),
  WorkspaceTerminalSshProfileSpec(:final profileId) =>
    WorkTargetCanonicalizer.resolve('ssh:${profileId.trim()}', home: home),
};

/// Cwd to `cd` into when starting a workspace shell.
///
/// Local/WSL keep [localCwd]. SSH/Termux only use a path that lives on that
/// target (matching folder, else [sshDefaultWorkingDirectory]). Empty means
/// skip `cd` and land in the remote home — never the local workspace root.
String workspaceShellLaunchWorkingDirectory({
  required WorkspaceTerminalSessionSpec spec,
  required List<WorkspaceFolder> folders,
  required String localCwd,
  required RuntimeTarget home,
  required bool usesPosixPaths,
  String sshDefaultWorkingDirectory = '',
}) {
  final requested = localCwd.trim();
  final target = runtimeTargetForWorkspaceShellSpec(spec, home: home);
  if (!usesSshTransport(target.kind)) return requested;

  final ownerId = targetIdForFolderPaths(
    folders,
    [requested],
    usesPosixPaths: usesPosixPaths,
    matchSubpaths: true,
  );
  if (ownerId != null) {
    final owner = WorkTargetCanonicalizer.resolve(ownerId, home: home);
    if (_sameSshTarget(owner, target)) return requested;
  }

  final onTarget = folderPathsForTarget(folders, target.id);
  if (onTarget.isNotEmpty) return onTarget.first.trim();

  return sshDefaultWorkingDirectory.trim();
}

/// Whether a panel cwd-sync should rewrite [spec]'s working directory.
bool workspaceShellShouldApplySyncedCwd({
  required WorkspaceTerminalSessionSpec spec,
  required String syncedCwd,
  required List<WorkspaceFolder> folders,
  required RuntimeTarget home,
  required bool usesPosixPaths,
}) {
  final requested = syncedCwd.trim();
  if (requested.isEmpty) return false;
  return workspaceShellLaunchWorkingDirectory(
        spec: spec,
        folders: folders,
        localCwd: requested,
        home: home,
        usesPosixPaths: usesPosixPaths,
      ) ==
      requested;
}

bool workspaceShellCanConnect({
  required WorkspaceTerminalSessionSpec spec,
  required String cwd,
  required RuntimeTarget home,
}) {
  if (cwd.trim().isNotEmpty) return true;
  return usesSshTransport(
    runtimeTargetForWorkspaceShellSpec(spec, home: home).kind,
  );
}

bool _sameSshTarget(RuntimeTarget a, RuntimeTarget b) {
  if (!usesSshTransport(a.kind) || !usesSshTransport(b.kind)) return false;
  if (a.kind != b.kind) return false;
  return (a.sshProfileId ?? '') == (b.sshProfileId ?? '');
}

/// Persistence codec for workspace shell specs (workbench-layout v2).
Map<String, Object?> workspaceTerminalSpecToJson(
  WorkspaceTerminalSessionSpec spec,
) => switch (spec) {
  WorkspaceTerminalLocalSpec(:final shellPath) => {
    'type': 'local',
    'shellPath': shellPath,
  },
  WorkspaceTerminalWorkspaceTargetSpec(:final targetId) => {
    'type': 'target',
    'targetId': targetId,
  },
  WorkspaceTerminalSshProfileSpec(:final profileId) => {
    'type': 'sshProfile',
    'profileId': profileId,
  },
};

/// Null for malformed input; callers drop the owning persisted tab.
WorkspaceTerminalSessionSpec? workspaceTerminalSpecFromJson(Object? json) {
  if (json is! Map) return null;
  final type = json['type'];
  if (type is! String) return null;
  return switch (type) {
    'local' => switch (json['shellPath']) {
      final String shellPath => WorkspaceTerminalLocalSpec(shellPath),
      _ => null,
    },
    'target' => switch (json['targetId']) {
      final String targetId => WorkspaceTerminalWorkspaceTargetSpec(targetId),
      _ => null,
    },
    'sshProfile' => switch (json['profileId']) {
      final String profileId => WorkspaceTerminalSshProfileSpec(profileId),
      _ => null,
    },
    _ => null,
  };
}
