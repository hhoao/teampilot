import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Gemini runtime services injected after home storage is ready.
///
/// Only the credential source — the API key for the agent process environment.
/// The credential store is not reachable from the pre-configure registration,
/// so the host falls back to a null credential source (key omitted; gemini
/// falls back to its own auth) until the registry is configured with this
/// entry.
final class GeminiBootstrapEntry implements CliBootstrapEntry {
  const GeminiBootstrapEntry({required this.credentialSource});

  /// Returns the stored Gemini API key, or null when unset.
  final String? Function() credentialSource;
}
