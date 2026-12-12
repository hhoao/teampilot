import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// True when both sides are known and normalize to different version tokens.
///
/// Deliberately string inequality after [cliVersionToken], not semver ordering:
/// this matches the settings readiness card and avoids claiming an update when
/// a vendor publishes a non-semver build id.
bool isVersionUpdateAvailable({
  required String? installed,
  required String? latest,
}) {
  if (installed == null || latest == null) return false;
  final installedToken = cliVersionToken(installed) ?? installed.trim();
  final latestToken = cliVersionToken(latest) ?? latest.trim();
  return installedToken != latestToken;
}

/// Version token for display, falling back to the raw string or [unknown].
String displayCliVersion(String? installed, String unknown) {
  if (installed == null || installed.trim().isEmpty) return unknown;
  return cliVersionToken(installed) ?? installed;
}
