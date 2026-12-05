import 'package:flutter/foundation.dart';

import 'app_provider_config.dart';

/// Host model catalog used by provider hosts and bootstrap entries.
abstract interface class AgentApiModelCatalog {
  Listenable get catalogUpdates;

  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  });

  Future<void> ensureLoaded({
    required String providerId,
    required AppProviderConfig provider,
    String? accessToken,
    bool forceRefresh = false,
  });
}
