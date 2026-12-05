import 'dart:convert';

import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Shared JSON metadata trust writer for Claude-family configuration formats.
/// Agent packages supply only their native filename and seed values.
abstract class MetadataWorkspaceTrustCapability
    implements WorkspaceTrustCapability {
  const MetadataWorkspaceTrustCapability();

  String get metadataFileName;
  Map<String, Object?> get defaultMetadata;
  Map<String, Object?> get defaultProjectConfig;

  @override
  Future<void> provisionWorkspace(WorkspaceTrustContext context) async {
    final fs = context.fs;
    final configRoot = context.configRoot.trim();
    if (configRoot.isEmpty) return;
    await fs.ensureDir(configRoot);
    final metadataPath = fs.pathContext.join(configRoot, metadataFileName);
    final metadata = await context.profileInfrastructure
        .metadataWithTrustedProjects(
          metadataPath: metadataPath,
          defaultMetadata: defaultMetadata,
          defaultProjectConfig: defaultProjectConfig,
          directories: context.directories,
        );
    final encoded = const JsonEncoder.withIndent('  ').convert(metadata);
    if ((await fs.readString(metadataPath)) == encoded) return;
    await fs.atomicWrite(metadataPath, encoded);
  }
}
