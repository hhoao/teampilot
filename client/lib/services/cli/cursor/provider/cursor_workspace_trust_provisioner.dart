import '../../../../utils/workspace/trusted_project_paths.dart';
import '../../../../utils/workspace/workspace_path_utils.dart';
import '../../../io/filesystem.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

/// Writes Cursor CLI `.workspace-trusted` markers under `$HOME/.cursor/projects/`.
///
/// Used for personal / native team launches (real [homeRoot]) and mixed mode
/// (isolated fake [homeRoot]). Path variants follow [workspaceMetadataKeys] so
/// Path variants follow [workspaceMetadataKeys] so Windows / WSL slug lookups
/// match `cursor-agent --workspace`. Markers live under `.cursor/projects/`.
final class CursorWorkspaceTrustProvisioner {
  CursorWorkspaceTrustProvisioner({
    required Filesystem fs,
    required bool usesPosixPaths,
  }) : _fs = fs,
       _usesPosixPaths = usesPosixPaths;

  final Filesystem _fs;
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
        workspaceMetadataKeys(trimmed, usesPosixPaths: usesPosixPaths),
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
    final keys = await collectTrustedProjectKeys(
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
