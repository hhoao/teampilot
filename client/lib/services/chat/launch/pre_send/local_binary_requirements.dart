import 'package:teampilot_common/agent_id.dart';
import 'package:collection/collection.dart';

import '../../../../models/cli_binary_kind.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../../../models/workspace.dart';
import '../../../../models/workspace_topology.dart';
import '../../../cli/preset_resolver.dart';
import '../../../remote/remote_cli_requirements.dart';
import '../../../storage/work_target_canonicalizer.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import '../session/launch_acp_policy.dart';

/// One binary the current draft will spawn on a non-SSH (local) host.
///
/// Local binaries are resolved from user-configured paths / startup discovery
/// instead of an SSH probe, so this carries no target: there is exactly one
/// local host.
class LocalBinaryRequirement {
  const LocalBinaryRequirement(this.cli, {this.kind = CliBinaryKind.cli});

  final AgentId cli;
  final CliBinaryKind kind;

  /// Stable identity for dedupe / banner keys.
  String get key => '${kind.name}|${cli.value}';
}

/// Local binaries required by [placement] (members placed on local/WSL hosts).
///
/// [acpSeed] is the CLI's ACP preference; when a member will run ACP chat and
/// its CLI needs a separate adapter binary, an extra `kind: adapter`
/// requirement is added.
List<LocalBinaryRequirement> localBinaryRequirementsForPlacement({
  required AgentExecutionCapabilities executionCapabilities,
  required TeamProfile team,
  required MemberPlacementByTarget placement,
  required List<CliPreset> globalPresets,
  required RuntimeTarget home,
  MemberAcpSeed? acpSeed,
  bool Function(AgentId cli)? separateAdapterFor,
}) {
  final out = <LocalBinaryRequirement>[];
  final seen = <String>{};
  final usesSeparateAdapter =
      separateAdapterFor ?? executionCapabilities.usesSeparateAcpAdapter;

  for (final entry in placement.entries) {
    final target = WorkTargetCanonicalizer.resolve(entry.key, home: home);
    if (usesSshTransport(target.kind)) continue;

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
      final cliRequirement = LocalBinaryRequirement(cli);
      if (seen.add(cliRequirement.key)) out.add(cliRequirement);

      final memberAcp = resolveAcpOnTarget(
        executionCapabilities: executionCapabilities,
        targetId: target.id,
        cli: cli,
        requested: acpSeed?.call(cli) ?? false,
      );
      if (!memberAcp || !usesSeparateAdapter(cli)) {
        continue;
      }
      final adapterRequirement = LocalBinaryRequirement(
        cli,
        kind: CliBinaryKind.adapter,
      );
      if (seen.add(adapterRequirement.key)) out.add(adapterRequirement);
    }
  }
  return out;
}

/// Local binaries required by a Simple (personal) launch.
///
/// When [requestedAcp] is true and the CLI needs a separate ACP adapter, a
/// second `kind: adapter` requirement is added. [separateAdapterFor] overrides
/// the package-only execution-view lookup for host-owned adapter settings.
List<LocalBinaryRequirement> localBinaryRequirementsForSimpleLaunch({
  required AgentExecutionCapabilities executionCapabilities,
  required Workspace workspace,
  required String projectFolderPath,
  required AgentId cli,
  required bool requestedAcp,
  required RuntimeTarget home,
  required bool usesPosixPaths,
  bool Function(AgentId cli)? separateAdapterFor,
}) {
  final target = projectFolderTarget(
    workspace: workspace,
    projectFolderPath: projectFolderPath,
    home: home,
    usesPosixPaths: usesPosixPaths,
  );
  if (target == null || usesSshTransport(target.kind)) return const [];

  final usesSeparateAdapter =
      separateAdapterFor ?? executionCapabilities.usesSeparateAcpAdapter;
  return [
    LocalBinaryRequirement(cli),
    if (requestedAcp && usesSeparateAdapter(cli))
      LocalBinaryRequirement(cli, kind: CliBinaryKind.adapter),
  ];
}
