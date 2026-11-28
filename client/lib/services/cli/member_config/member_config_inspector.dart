import 'package:teampilot/models/agent_identity.dart';

import '../preset_resolver.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import '../../io/filesystem.dart';
import '../../storage/home_storage.dart';
import '../../storage/runtime_context.dart' show RuntimeContext;
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import '../cli_session_capability.dart';
import './member_config_inspection_capability.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'package:teampilot/services/host/agent_catalog.dart';
import 'member_config_detail.dart';

/// Resolves a team member's real CLI CONFIG_DIR (runtime dir, with team-layer
/// fallback) and reads it via the CLI's [MemberConfigInspectionCapability].
class MemberConfigInspector {
  MemberConfigInspector({
    required HomeStorage storage,
    RuntimeLayout? layout,
    Filesystem? fs,
    AgentCapabilityCatalog? registry,
  }) : _fs = fs ?? storage.fs,
       _layout =
           layout ??
           RuntimeLayout(
             teampilotRoot: storage.appDataRoot,
             fs: fs ?? storage.fs,
           ),
       _registry = registry ?? AgentCatalog.instance;

  final Filesystem _fs;
  final RuntimeLayout _layout;
  final AgentCapabilityCatalog _registry;

  Future<MemberConfigDetail> inspect({
    required String workspaceId,
    required String sessionId,
    required TeamProfile team,
    required TeamMemberConfig member,
    RuntimeContext? workContext,
    List<CliPreset> globalPresets = const [],
    bool preferExpectedRuntimeDir = false,
  }) async {
    final cli = memberLaunchCli(
      team: team,
      member: member,
      globalPresets: globalPresets,
    );
    final tool = cli.value;
    final fs = workContext?.filesystem ?? _fs;
    final layout = workContext?.layout ?? _layout;

    final resolved = await _resolveDir(
      workspaceId: workspaceId,
      sessionId: sessionId,
      team: team,
      member: member,
      tool: tool,
      layout: layout,
      fs: fs,
      preferExpectedRuntimeDir: preferExpectedRuntimeDir,
    );
    if (resolved == null) {
      return MemberConfigDetail.none(cli: cli);
    }

    final capability =
        _registry.capability<MemberConfigInspectionCapability>(cli) ??
        const DefaultMemberConfigInspection();

    return capability.inspect(
      MemberConfigContext(
        cli: cli,
        configDir: resolved.dir,
        sourceLayer: resolved.layer,
        mcpSnapshotPath: layout.identityMcpServersFile(team.id),
        provider: member.provider,
        model: member.model,
        fs: fs,
      ),
    );
  }

  Future<_ResolvedDir?> _resolveDir({
    required String workspaceId,
    required String sessionId,
    required TeamProfile team,
    required TeamMemberConfig member,
    required String tool,
    required RuntimeLayout layout,
    required Filesystem fs,
    bool preferExpectedRuntimeDir = false,
  }) async {
    final trimmedWorkspaceId = workspaceId.trim();
    final trimmedSessionId = sessionId.trim();
    if (trimmedWorkspaceId.isNotEmpty && trimmedSessionId.isNotEmpty) {
      final memberId = team.teamMode == TeamMode.mixed
          ? ClaudeTeamRosterService.safeClaudePathSegment(member.id)
          : null;
      final cli = isBuiltInAgentId(tool) ? tryDecodeAgentId(tool) : null;
      final runtimeDir = cli != null
          ? sessionConfigDirForTool(
              cli,
              layout,
              workspaceId: trimmedWorkspaceId,
              sessionId: trimmedSessionId,
              memberId: memberId,
              teamId: team.teamMode == TeamMode.mixed ? team.id : null,
            )
          : layout.sessionRuntimeToolDir(
              trimmedWorkspaceId,
              trimmedSessionId,
              tool,
              memberId: memberId,
            );
      if (preferExpectedRuntimeDir || (await fs.stat(runtimeDir)).isDirectory) {
        return _ResolvedDir(runtimeDir, MemberConfigSourceLayer.runtime);
      }
    }
    final teamDir = layout.identityToolDir(team.id, tool);
    if ((await fs.stat(teamDir)).isDirectory) {
      return _ResolvedDir(teamDir, MemberConfigSourceLayer.team);
    }
    return null;
  }
}

class _ResolvedDir {
  const _ResolvedDir(this.dir, this.layer);
  final String dir;
  final MemberConfigSourceLayer layer;
}
