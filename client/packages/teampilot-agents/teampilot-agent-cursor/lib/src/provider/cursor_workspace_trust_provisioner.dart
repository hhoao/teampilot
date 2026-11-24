import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cursor_workspace_trust.dart';

/// Writes Cursor CLI `.workspace-trusted` markers under `$HOME/.cursor/projects/`.
///
/// Used for personal / native team launches (real [homeRoot]) and mixed mode
/// (isolated fake [homeRoot]). Path variants follow [workspaceMetadataKeys] so
/// Path variants follow [workspaceMetadataKeys] so Windows / WSL slug lookups
/// match `cursor-agent --workspace`. Markers live under `.cursor/projects/`.
final class CursorWorkspaceTrustProvisioner {
  CursorWorkspaceTrustProvisioner({
    required AgentWritableFileSystem fs,
    required bool usesPosixPaths,
  }) : _fs = fs,
       _usesPosixPaths = usesPosixPaths;

  final AgentWritableFileSystem _fs;
  final bool _usesPosixPaths;

  /// Every workspace path string cursor-agent may resolve for a launch.
  static Set<String> workspacePathKeys({
    String? workingDirectory,
    Iterable<String> additionalDirectories = const [],
    required bool usesPosixPaths,
  }) {
    final keys = <String>{};
    void add(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      keys.addAll(
        agentWorkspaceMetadataKeys(trimmed, usesPosixPaths: usesPosixPaths),
      );
    }

    add(workingDirectory ?? '');
    for (final directory in additionalDirectories) {
      add(directory);
    }
    return keys;
  }

  Future<void> provisionLaunchWorkspaces({
    required String homeRoot,
    String? workingDirectory,
    Iterable<String> additionalDirectories = const [],
  }) async {
    final keys = await agentCollectTrustedProjectKeys(
      fs: _fs,
      usesPosixPaths: _usesPosixPaths,
      directories: [
        if (workingDirectory?.trim().isNotEmpty ?? false)
          workingDirectory!.trim(),
        for (final directory in additionalDirectories)
          if (directory.trim().isNotEmpty) directory.trim(),
      ],
    );
    await provision(homeRoot: homeRoot, workspacePaths: keys);
  }

  Future<void> provision({
    required String homeRoot,
    required Iterable<String> workspacePaths,
  }) async {
    final home = homeRoot.trim();
    if (home.isEmpty) return;

    for (final path in workspacePaths) {
      final normalized = path.trim();
      if (normalized.isEmpty) continue;

      final trustPath = CursorWorkspaceTrust.trustMarkerPath(
        home,
        normalized,
        pathContext: _fs.pathContext,
      );
      await _fs.ensureDir(_fs.pathContext.dirname(trustPath));
      await _fs.atomicWrite(
        trustPath,
        CursorWorkspaceTrust.buildTrustMarkerJson(normalized),
      );
    }
  }
}
