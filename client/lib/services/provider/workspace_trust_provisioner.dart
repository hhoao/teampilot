import '../../utils/workspace/trusted_project_paths.dart';
import '../cli/claude/capabilities/provider.dart';
import '../cli/codex/capabilities/provider.dart';
import '../cli/cursor/capabilities/provider.dart';
import '../cli/flashskyai/capabilities/provider.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';
import '../cli/cursor/provider/cursor_workspace_trust_provisioner.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'config_profile_infrastructure.dart';

/// Pre-trusts workspace directories at the workspace config layer so the first
/// session launch does not block on interactive CLI trust dialogs.
final class WorkspaceTrustProvisioner {
  WorkspaceTrustProvisioner({
    required RuntimeLayout layout,
    required Filesystem fs,
    required HomeStorage storage,
    ConfigProfileInfrastructure? profileInfra,
  }) : _layout = layout,
       _fs = fs,
       _usesPosixPaths = storage.usesPosixPaths,
       _profileInfra =
           profileInfra ??
           ConfigProfileInfrastructure(
             basePath: layout.teampilotRoot,
             layout: layout,
             storage: storage,
             fs: fs,
           );

  final RuntimeLayout _layout;
  final Filesystem _fs;
  final bool _usesPosixPaths;
  final ConfigProfileInfrastructure _profileInfra;

  Future<void> provisionWorkspace({
    required String workspaceId,
    required Iterable<String> directories,
    Iterable<String> tools = const [
      ClaudeProviderCapability.toolId,
      FlashskyaiProviderCapability.toolId,
      CodexProviderCapability.toolId,
      CursorProviderCapability.toolId,
    ],
  }) async {
    final paths = [
      for (final directory in directories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    if (paths.isEmpty) return;

    final toolIds = {
      for (final tool in tools)
        if (tool.trim().isNotEmpty) tool.trim(),
    };
    final tasks = <Future<void>>[];
    if (toolIds.contains(ClaudeProviderCapability.toolId)) {
      tasks.add(
        _provisionClaudeFamilyMetadata(
          workspaceId: workspaceId,
          tool: ClaudeProviderCapability.toolId,
          metadataFileName: ClaudeProviderCapability.metadataFileName,
          defaultMetadata: ClaudeProviderCapability.defaultMetadata,
          defaultProjectConfig: ClaudeProviderCapability.defaultProjectConfig,
          directories: paths,
        ),
      );
    }
    if (toolIds.contains(FlashskyaiProviderCapability.toolId)) {
      tasks.add(
        _provisionClaudeFamilyMetadata(
          workspaceId: workspaceId,
          tool: FlashskyaiProviderCapability.toolId,
          metadataFileName: FlashskyaiProviderCapability.metadataFileName,
          defaultMetadata: FlashskyaiProviderCapability.defaultMetadata,
          defaultProjectConfig:
              FlashskyaiProviderCapability.defaultProjectConfig,
          directories: paths,
        ),
      );
    }
    if (toolIds.contains(CodexProviderCapability.toolId)) {
      tasks.add(
        _provisionCodexTrust(workspaceId: workspaceId, directories: paths),
      );
    }
    if (toolIds.contains(CursorProviderCapability.toolId)) {
      tasks.add(
        _provisionCursorTrust(workspaceId: workspaceId, directories: paths),
      );
    }
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
  }

  Future<void> _provisionClaudeFamilyMetadata({
    required String workspaceId,
    required String tool,
    required String metadataFileName,
    required Map<String, Object?> defaultMetadata,
    required Map<String, Object?> defaultProjectConfig,
    required List<String> directories,
  }) {
    return _profileInfra.writeWorkspaceTrustedProjectsMetadata(
      workspaceId: workspaceId,
      tool: tool,
      metadataFileName: metadataFileName,
      defaultMetadata: defaultMetadata,
      defaultProjectConfig: defaultProjectConfig,
      directories: directories,
    );
  }

  Future<void> _provisionCodexTrust({
    required String workspaceId,
    required List<String> directories,
  }) async {
    final codexDir = _layout.workspaceConfigToolDir(
      workspaceId,
      CodexProviderCapability.toolId,
    );
    await _fs.ensureDir(codexDir);
    final configPath = _fs.pathContext.join(codexDir, 'config.toml');
    final existing = await _fs.readString(configPath) ?? '';
    final keys = await collectTrustedProjectKeys(
      fs: _fs,
      usesPosixPaths: _usesPosixPaths,
      directories: directories,
    );
    final updated = CodexProjectTrustToml.applyTrustedDirectories(
      existing,
      keys,
      usesPosixPaths: _usesPosixPaths,
    );
    if (updated == existing.trim()) return;
    await _fs.atomicWrite(configPath, updated);
  }

  Future<void> _provisionCursorTrust({
    required String workspaceId,
    required List<String> directories,
  }) async {
    final toolDir = _layout.workspaceConfigToolDir(
      workspaceId,
      CursorProviderCapability.toolId,
    );
    final homeRoot = _fs.pathContext.join(
      toolDir,
      CursorSessionConfigDir.homeSegment,
    );
    await CursorWorkspaceTrustProvisioner(
      fs: _fs,
      usesPosixPaths: _usesPosixPaths,
    ).provision(
      homeRoot: homeRoot,
      workspacePaths: {
        for (final directory in directories)
          ...await collectTrustedProjectKeys(
            fs: _fs,
            usesPosixPaths: _usesPosixPaths,
            directories: [directory],
          ),
      },
    );
  }
}
