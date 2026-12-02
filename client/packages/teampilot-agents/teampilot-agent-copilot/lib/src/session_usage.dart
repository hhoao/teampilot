import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Live usage comes from ACP `usage_update` ([CopilotAcpUsageLog]).
///
/// Copilot does not publish a stable per-session token transcript that
/// TeamPilot can scan, so this capability discovers no files.
final class CopilotSessionUsageCapability implements SessionUsageCapability {
  const CopilotSessionUsageCapability();

  @override
  Future<List<SessionUsageSource>> discoverUsageSources(
    UsageScanContext ctx,
  ) async => const [];

  @override
  Future<UsageScanResult> scanUsageSource({
    required UsageScanContext ctx,
    required SessionUsageSource source,
    required UsageCursor? cursor,
  }) async {
    return UsageScanResult(
      events: const [],
      nextCursor: cursor ?? UsageCursor.empty,
    );
  }
}
