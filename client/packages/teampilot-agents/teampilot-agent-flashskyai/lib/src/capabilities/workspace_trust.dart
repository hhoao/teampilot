import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/flashskyai_provider.dart';

final class FlashskyaiWorkspaceTrustCapability
    extends MetadataWorkspaceTrustCapability {
  const FlashskyaiWorkspaceTrustCapability();

  @override
  String get metadataFileName => FlashskyaiProviderCapability.metadataFileName;

  @override
  Map<String, Object?> get defaultMetadata =>
      FlashskyaiProviderCapability.defaultMetadata;

  @override
  Map<String, Object?> get defaultProjectConfig =>
      FlashskyaiProviderCapability.defaultProjectConfig;
}
