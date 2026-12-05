import 'package:flutter/foundation.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Records catalog refreshes without requiring the app catalog/storage stack.
final class FakeApiModelCatalog extends ChangeNotifier
    implements AgentApiModelCatalog {
  FakeApiModelCatalog({this.modelIds = const []});

  final List<String> modelIds;
  int ensureLoadedCalls = 0;
  String? lastProviderId;
  String? lastAccessToken;
  bool? lastForceRefresh;

  @override
  Listenable get catalogUpdates => this;

  @override
  List<String> modelIdsFor({
    required String providerId,
    AppProviderConfig? provider,
  }) => modelIds;

  @override
  Future<void> ensureLoaded({
    required String providerId,
    required AppProviderConfig provider,
    String? accessToken,
    bool forceRefresh = false,
  }) async {
    ensureLoadedCalls++;
    lastProviderId = providerId;
    lastAccessToken = accessToken;
    lastForceRefresh = forceRefresh;
  }
}
