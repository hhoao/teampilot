import 'package:teampilot_common/agent_id.dart';

import '../../cubits/session_preferences_cubit.dart';
import '../../models/cli_binary_kind.dart';

/// Returns located entry counts for boot logging.
Future<({int cliCount, int adapterCount, int toolchainCount})>
runLocalCliDiscovery({
  required SessionPreferencesCubit cubit,
  required Future<Map<AgentId, String>> Function() locateCli,
  required Future<Map<AgentId, String>> Function() locateAdapters,
  required Future<Map<String, String>> Function() locateToolchains,
  required Future<String?> Function(String path) probeInstalled,
  Future<String?> Function(AgentId cli)? resolveAdapterVersion,
}) async {
  final cliPaths = await locateCli();
  final acpPaths = await locateAdapters();
  final toolchainPaths = await locateToolchains();
  cubit.mergeLocatedExecutables(cliPaths);
  cubit.mergeLocatedAcpAdapters(acpPaths);
  cubit.mergeLocatedToolchains(toolchainPaths);
  // Unblock the landing local-binary gate as soon as paths are known; version
  // probing below is cosmetic and must not delay first submit.
  cubit.markLocalDiscoveryCompleted();

  Future<void> probe(AgentId cli, CliBinaryKind kind, String path) async {
    final version = await probeInstalled(path);
    cubit.mergeBinaryVersion(cli: cli, kind: kind, installed: version);
  }

  for (final e in cliPaths.entries) {
    await probe(e.key, CliBinaryKind.cli, e.value);
  }
  for (final e in acpPaths.entries) {
    final reported = await resolveAdapterVersion?.call(e.key);
    if (reported != null && reported.isNotEmpty) {
      cubit.mergeBinaryVersion(
        cli: e.key,
        kind: CliBinaryKind.adapter,
        installed: reported,
      );
      continue;
    }
    await probe(e.key, CliBinaryKind.adapter, e.value);
  }

  return (
    cliCount: cliPaths.length,
    adapterCount: acpPaths.length,
    toolchainCount: toolchainPaths.length,
  );
}
