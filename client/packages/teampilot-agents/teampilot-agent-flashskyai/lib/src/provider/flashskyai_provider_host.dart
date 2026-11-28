import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'flashskyai_live_import.dart';
import 'flashskyai_provider.dart';
import 'flashskyai_session_home_materializer.dart';

/// Host side of the FlashSkyAI provider: live import plus session-home
/// materialization.
final class FlashskyaiProviderHost extends FlashskyaiProviderCapability
    implements SessionHomeMaterializer {
  const FlashskyaiProviderHost({
    this.environment = const AgentHostEnvironment.standard(),
  });

  final AgentHostEnvironment environment;

  @override
  Future<ProviderCatalogSnapshot> loadFromLiveSources(
    ProviderCatalogLoadContext context,
  ) => FlashskyaiLiveImport.loadSnapshot(context);

  @override
  Future<SessionHomeContribution> materializeSessionHome(
    SessionHomeContext ctx,
  ) => FlashskyaiSessionHomeMaterializer(
    hostEnvironment: environment,
  ).materializeSessionHome(ctx);
}
