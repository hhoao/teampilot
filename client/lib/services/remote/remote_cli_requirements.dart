import 'package:teampilot_common/agent_id.dart';
import 'package:collection/collection.dart';

import '../../models/cli_binary_kind.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../models/workspace.dart';
import '../../models/workspace_folder.dart';
import '../../models/workspace_topology.dart';
import '../../utils/workspace/workspace_path_utils.dart';
import '../cli/preset_resolver.dart';
import '../chat/launch/session/launch_acp_policy.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../storage/work_target_canonicalizer.dart';

/// One required remote binary (a CLI, or a separate ACP adapter) for an SSH
/// machine used by the current placement.
class RemoteCliRequirement {
  const RemoteCliRequirement({
    required this.target,
    required this.cli,
    required this.hostLabel,
    this.kind = CliBinaryKind.cli,
  });

  final RuntimeTarget target;
  final AgentId cli;
  final String hostLabel;
  final CliBinaryKind kind;

  String get cacheKey => '${target.id}|${kind.name}|${cli.value}';
}

/// Collects distinct (SSH target × CLI) pairs required by [placement].
List<RemoteCliRequirement> remoteCliRequirementsForPlacement({
  required AgentExecutionCapabilities executionCapabilities,
  required Workspace workspace,
  required TeamProfile team,
  required MemberPlacementByTarget placement,
  required List<CliPreset> globalPresets,
  required List<RuntimeTarget> selectableTargets,
  MemberAcpSeed? acpSeed,
  bool Function(AgentId cli)? separateAdapterFor,
}) {
  final byId = {for (final t in selectableTargets) t.id: t};
  final out = <String, RemoteCliRequirement>{};
  final usesSeparateAdapter =
      separateAdapterFor ?? executionCapabilities.usesSeparateAcpAdapter;

  for (final entry in placement.entries) {
    final targetId = entry.key;
    final target = byId[targetId];
    if (target == null || !usesSshTransport(target.kind)) continue;

    for (final memberEntry in entry.value.entries) {
      if (memberEntry.value <= 0) continue;
      final member = team.members
          .where((m) => m.id == memberEntry.key)
          .firstOrNull;
      if (member == null || !member.isValid) continue;
      final cli = memberLaunchCli(
        team: team,
        member: member,
        globalPresets: globalPresets,
      );
      final hostLabel = target.label.trim().isNotEmpty
          ? target.label
          : target.id;
      final requirement = RemoteCliRequirement(
        target: target,
        cli: cli,
        hostLabel: hostLabel,
      );
      out.putIfAbsent(requirement.cacheKey, () => requirement);

      final memberAcp = resolveAcpOnTarget(
        executionCapabilities: executionCapabilities,
        cli: cli,
        targetId: target.id,
        requested: acpSeed?.call(cli) ?? false,
      );
      if (!memberAcp || !usesSeparateAdapter(cli)) {
        continue;
      }
      final adapter = RemoteCliRequirement(
        target: target,
        cli: cli,
        hostLabel: hostLabel,
        kind: CliBinaryKind.adapter,
      );
      out.putIfAbsent(adapter.cacheKey, () => adapter);
    }
  }
  return out.values.toList();
}

/// Target that owns [projectFolderPath] (falls back to the first folder).
///
/// Null when the workspace has no folder at all.
RuntimeTarget? projectFolderTarget({
  required Workspace workspace,
  required String projectFolderPath,
  required RuntimeTarget home,
  required bool usesPosixPaths,
}) {
  final normalized = normalizeWorkspacePath(
    projectFolderPath,
    usesPosixPaths: usesPosixPaths,
  );
  WorkspaceFolder? folder;
  for (final candidate in workspace.folders) {
    if (workspacePathsEqual(
      candidate.path,
      normalized,
      usesPosixPaths: usesPosixPaths,
    )) {
      folder = candidate;
      break;
    }
  }
  folder ??= workspace.folders.firstOrNull;
  if (folder == null) return null;

  return WorkTargetCanonicalizer.resolve(folder.targetId, home: home);
}

/// SSH target for [projectFolderPath] when that folder is on a remote machine.
RuntimeTarget? sshTargetForProjectFolder({
  required Workspace workspace,
  required String projectFolderPath,
  required List<RuntimeTarget> selectableTargets,
  required RuntimeTarget home,
  required bool usesPosixPaths,
}) {
  final resolved = projectFolderTarget(
    workspace: workspace,
    projectFolderPath: projectFolderPath,
    home: home,
    usesPosixPaths: usesPosixPaths,
  );
  if (resolved == null || !usesSshTransport(resolved.kind)) return null;

  return selectableTargets
          .where((t) => t.id == resolved.id && usesSshTransport(t.kind))
          .firstOrNull ??
      resolved;
}

/// Required remote binaries for a Simple (personal) launch on an SSH folder.
///
/// When [requestedAcp] is true and the CLI needs a separate ACP adapter, a
/// second `kind: adapter` requirement is appended. [separateAdapterFor]
/// overrides the package-only execution-view lookup for host-owned settings.
List<RemoteCliRequirement> remoteCliRequirementsForSimpleLaunch({
  required AgentExecutionCapabilities executionCapabilities,
  required Workspace workspace,
  required String projectFolderPath,
  required AgentId cli,
  required List<RuntimeTarget> selectableTargets,
  required RuntimeTarget home,
  required bool usesPosixPaths,
  bool requestedAcp = false,
  bool Function(AgentId cli)? separateAdapterFor,
}) {
  final target = sshTargetForProjectFolder(
    workspace: workspace,
    projectFolderPath: projectFolderPath,
    selectableTargets: selectableTargets,
    home: home,
    usesPosixPaths: usesPosixPaths,
  );
  if (target == null) return const [];

  final usesSeparateAdapter =
      separateAdapterFor ?? executionCapabilities.usesSeparateAcpAdapter;
  final hostLabel = target.label.trim().isNotEmpty ? target.label : target.id;
  return [
    RemoteCliRequirement(target: target, cli: cli, hostLabel: hostLabel),
    if (requestedAcp && usesSeparateAdapter(cli))
      RemoteCliRequirement(
        target: target,
        cli: cli,
        hostLabel: hostLabel,
        kind: CliBinaryKind.adapter,
      ),
  ];
}
