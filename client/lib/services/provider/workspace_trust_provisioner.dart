import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../cli/agent_capability_catalog.dart';
import '../io/filesystem.dart';
import '../storage/home_storage.dart';
import 'config_profile_infrastructure.dart';

/// Pre-trusts workspace directories at the workspace config layer so the first
/// session launch does not block on interactive CLI trust dialogs.
final class WorkspaceTrustProvisioner {
  WorkspaceTrustProvisioner({
    required RuntimeLayout layout,
    required Filesystem fs,
    required HomeStorage storage,
    ConfigProfileInfrastructure? profileInfra,
    required AgentCapabilityCatalog registry,
  }) : _layout = layout,
       _fs = fs,
       _usesPosixPaths = storage.usesPosixPaths,
       _registry = registry,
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
  final AgentCapabilityCatalog _registry;
  final ConfigProfileInfrastructure _profileInfra;

  Future<void> provisionWorkspace({
    required String workspaceId,
    required Iterable<String> directories,
    Iterable<String>? tools,
  }) async {
    final paths = [
      for (final directory in directories)
        if (directory.trim().isNotEmpty) directory.trim(),
    ];
    if (paths.isEmpty) return;

    final selectedTools = tools
        ?.map((tool) => tool.trim())
        .where((tool) => tool.isNotEmpty)
        .toSet();
    final tasks = <Future<void>>[];
    for (final definition
        in _registry.withCapability<WorkspaceTrustCapability>()) {
      if (selectedTools != null &&
          !selectedTools.contains(definition.id.value)) {
        continue;
      }
      final capability = _registry.capability<WorkspaceTrustCapability>(
        definition.id,
      );
      if (capability == null) continue;
      tasks.add(
        capability.provisionWorkspace(
          WorkspaceTrustContext(
            fs: _fs,
            configRoot: _layout.workspaceConfigToolDir(
              workspaceId,
              definition.id.value,
            ),
            directories: paths,
            usesPosixPaths: _usesPosixPaths,
            profileInfrastructure: _profileInfra,
          ),
        ),
      );
    }
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
  }
}
