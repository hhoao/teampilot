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
  }) => authority.lease(providerId: providerId, sessionId: sessionId);

  @override
  Future<bool> importLegacyAuthJson(String providerId) =>
      authority.importLegacyAuthJson(providerId);
}
