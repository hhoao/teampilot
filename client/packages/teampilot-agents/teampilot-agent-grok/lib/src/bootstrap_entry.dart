import 'package:teampilot_agent_api/teampilot_agent_api.dart';

import 'provider/grok_credential_adapter.dart';
import 'provider/grok_models_service.dart';

/// Grok runtime services injected after home storage is ready.
///
/// The API key source is a sync closure because the ACP environment is built
/// synchronously; provider rows load asynchronously and are cached by the app
/// shell.
final class GrokBootstrapEntry implements CliBootstrapEntry {
  const GrokBootstrapEntry({
    required this.credentialSource,
    required this.authority,
    required this.adapter,
    required this.leaseEndpoint,
    this.modelsService,
  });

  /// Returns the stored xAI API key, or null when unset (API-key seats only).
  final String? Function() credentialSource;

  /// Control-plane single owner of the xAI refresh token.
  final AgentOAuthCredentialAuthority authority;

  /// Session-home credential injection.
  final GrokCredentialAdapter adapter;

  /// HTTP handler attached to the bus gateway.
  final CredentialLeaseEndpoint leaseEndpoint;

  /// Live model catalog probed from the signed-in account.
  final GrokModelsService? modelsService;
}
