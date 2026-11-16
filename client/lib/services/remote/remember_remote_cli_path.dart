import 'package:teampilot_common/agent_id.dart';

/// Caches a resolved remote CLI path into `targets.json` when it differs from
/// the stored per-target override.
Future<void> rememberRemoteCliPathIfNeeded({
  required String targetId,
  required AgentIdentityRef cli,
  required String resolvedPath,
  required Future<String?> Function(String targetId, String cliValue)
  readCliPathOverride,
  required Future<void> Function(String targetId, String cliValue, String path)
  writeCliPathOverride,
}) async {
  final trimmed = resolvedPath.trim();
  if (trimmed.isEmpty) return;
  final stored = (await readCliPathOverride(targetId, cli.value) ?? '').trim();
  if (trimmed == stored) return;
  await writeCliPathOverride(targetId, cli.value, trimmed);
}

/// Caches a resolved remote ACP adapter path into `targets.json` when it
/// differs from the stored per-target override.
Future<void> rememberRemoteAcpAdapterPathIfNeeded({
  required String targetId,
  required AgentIdentityRef cli,
  required String resolvedPath,
  required Future<String?> Function(String targetId, String cliValue)
  readAcpAdapterPathOverride,
  required Future<void> Function(String targetId, String cliValue, String path)
  writeAcpAdapterPathOverride,
}) async {
  final trimmed = resolvedPath.trim();
  if (trimmed.isEmpty) return;
  final stored = (await readAcpAdapterPathOverride(targetId, cli.value) ?? '')
      .trim();
  if (trimmed == stored) return;
  await writeAcpAdapterPathOverride(targetId, cli.value, trimmed);
}
