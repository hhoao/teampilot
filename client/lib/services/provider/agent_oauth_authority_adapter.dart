import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import '../provider/oauth_credential_authority.dart';

/// App implementation of [AgentOAuthCredentialAuthority].
final class AgentOAuthAuthorityAdapter implements AgentOAuthCredentialAuthority {
  AgentOAuthAuthorityAdapter(this.authority);

  final OAuthCredentialAuthority authority;

  @override
  Future<CredentialLease> lease({
    required String providerId,
    required String sessionId,
    bool forceRefresh = false,
  }) => authority.lease(
    providerId: providerId,
    sessionId: sessionId,
    forceRefresh: forceRefresh,
  );

  @override
  Future<bool> importLegacyAuthJson(String providerId) =>
      authority.importLegacyAuthJson(providerId);

  @override
  Future<CredentialHealth> status(String providerId) =>
      authority.status(providerId);

  @override
  Future<bool> recover(String providerId, String sessionId) =>
      authority.recover(providerId, sessionId);

  @override
  Future<bool> importFromLogin(String providerId, List<int> bytes) =>
      authority.importFromLogin(providerId, bytes);

  @override
  Future<void> revoke(String providerId) => authority.revoke(providerId);
}
