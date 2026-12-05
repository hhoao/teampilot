import '../preset_resolver.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/agent_id.dart';
import '../../io/filesystem.dart';
import '../../storage/home_storage.dart';
import '../../storage/runtime_context.dart' show RuntimeContext;
import '../cli_session_capability.dart';
import './member_config_inspection_capability.dart';
import 'package:teampilot/services/cli/agent_capability_catalog.dart';
import 'member_config_detail.dart';

/// Resolves a team member's real CLI CONFIG_DIR (runtime dir, with team-layer
/// fallback) and reads it via the CLI's [MemberConfigInspectionCapability].
class MemberConfigInspector {
  MemberConfigInspector({
    required HomeStorage storage,
    RuntimeLayout? layout,
    Filesystem? fs,
    required AgentCapabilityCatalog registry,
  }) : _fs = fs ?? storage.fs,
       _layout =
           layout ??
           RuntimeLayout(
             teampilotRoot: storage.appDataRoot,
             fs: fs ?? storage.fs,
           ),
       _registry = registry;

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
    final fs = workContext?.filesystem ?? _fs;
    final layout = workContext?.layout ?? _layout;

    final resolved = await _resolveDir(
      workspaceId: workspaceId,
      sessionId: sessionId,
      team: team,
      member: member,
      cli: cli,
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
        registry: _registry,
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
    required AgentId cli,
    required RuntimeLayout layout,
    required Filesystem fs,
    bool preferExpectedRuntimeDir = false,
  }) async {
    final trimmedWorkspaceId = workspaceId.trim();
    final trimmedSessionId = sessionId.trim();
    if (trimmedWorkspaceId.isNotEmpty && trimmedSessionId.isNotEmpty) {
      final memberId = sessionMemberPathSegmentForTool(
        cli,
        teamMode: team.teamMode,
        memberId: member.id,
        registry: _registry,
      );
      final runtimeDir = sessionConfigDirForTool(
        cli,
        layout,
        workspaceId: trimmedWorkspaceId,
        sessionId: trimmedSessionId,
        memberId: memberId,
        teamId: team.id,
        registry: _registry,
      );
      if (preferExpectedRuntimeDir || (await fs.stat(runtimeDir)).isDirectory) {
        return _ResolvedDir(runtimeDir, MemberConfigSourceLayer.runtime);
      }
    }
    final teamDir = layout.identityToolDir(team.id, cli.value);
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
