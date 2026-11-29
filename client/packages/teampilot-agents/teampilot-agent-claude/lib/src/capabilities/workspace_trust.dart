import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/claude_provider.dart';

final class ClaudeWorkspaceTrustCapability
    extends MetadataWorkspaceTrustCapability {
  const ClaudeWorkspaceTrustCapability();

  @override
  String get metadataFileName => ClaudeProviderCapability.metadataFileName;

  @override
  Map<String, Object?> get defaultMetadata =>
      ClaudeProviderCapability.defaultMetadata;

  @override
  Map<String, Object?> get defaultProjectConfig =>
      ClaudeProviderCapability.defaultProjectConfig;
}
