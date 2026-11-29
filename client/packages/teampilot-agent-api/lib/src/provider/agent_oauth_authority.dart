import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Control-plane owner of an OAuth refresh token, as seen by agent packages.
abstract interface class AgentOAuthCredentialAuthority {
  Future<CredentialLease> lease({
    required String providerId,
    required String sessionId,
    bool forceRefresh = false,
  });

  /// Migrates a legacy per-provider auth.json into the control plane.
  Future<bool> importLegacyAuthJson(String providerId);

  Future<CredentialHealth> status(String providerId);

  Future<bool> recover(String providerId, String sessionId);

  Future<bool> importFromLogin(String providerId, List<int> bytes);

  Future<void> revoke(String providerId);
}
