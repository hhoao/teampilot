import 'dart:convert';

import 'package:teampilot_agent_api/ports.dart';

import 'package:teampilot_common/teampilot_common.dart';
import 'mcp_shape_json.dart';

/// Computes the metadata file content with `mcpServers` merged.
///
/// Reads the existing file only; writing is the host plan's job.
Future<String> mergedMetadataMcpContent({
  required AgentFileSystem fs,
  required String configDir,
  required String metadataFileName,
  required List<McpServerSpec> servers,
}) async {
  final metaPath = fs.pathContext.join(configDir, metadataFileName);
  final stat = await fs.stat(metaPath);
  Map<String, Object?> existing;
  if (stat.isFile) {
    final text = await fs.readString(metaPath);
    existing = text == null || text.trim().isEmpty
        ? <String, Object?>{}
        : (jsonDecode(text) as Map).cast<String, Object?>();
  } else {
    existing = <String, Object?>{};
  }

  final mergedMcp = <String, Object?>{
    ...((existing['mcpServers'] as Map?)?.cast<String, Object?>() ??
        const <String, Object?>{}),
    ...ClaudeShapeMcpJson.mcpServersMap(servers),
  };
  existing['mcpServers'] = mergedMcp;

  return const JsonEncoder.withIndent('  ').convert(existing);
}
