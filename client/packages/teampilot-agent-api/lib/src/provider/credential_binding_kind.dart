import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// How an official-account provider resolves OAuth / credential files.
enum CredentialBindingKind {
  /// Symlink TeamPilot provider + session paths to the global CLI home credential.
  linked('linked'),

  /// Copy credentials into `<teampilotRoot>/providers/{cli}/{id}/`.
  isolated('isolated');

  const CredentialBindingKind(this.value);

  final String value;

  static CredentialBindingKind parse(Object? raw) {
    final normalized = raw?.toString().trim().toLowerCase() ?? '';
    for (final kind in CredentialBindingKind.values) {
      if (kind.value == normalized) return kind;
    }
    return CredentialBindingKind.linked;
  }
}

/// Config key under [AppProviderConfig.config] for [CredentialBindingKind].
const credentialBindingConfigKey = 'credentialBinding';

Map<String, Object?> withCredentialBinding(
  Map<String, Object?> config,
  CredentialBindingKind binding,
) {
  return {...config, credentialBindingConfigKey: binding.value};
}
