import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Doubao does not publish a stable per-session usage file.
final class DoubaoSessionUsageCapability implements SessionUsageCapability {
  const DoubaoSessionUsageCapability();

  @override
  Future<List<SessionUsageSource>> discoverUsageSources(
    UsageScanContext ctx,
  ) async => const [];

  @override
  Future<UsageScanResult> scanUsageSource({
    required UsageScanContext ctx,
    required SessionUsageSource source,
    required UsageCursor? cursor,
  }) async => UsageScanResult(
    events: const [],
    nextCursor: cursor ?? UsageCursor.empty,
  );
}
