import '../models/app_provider_config.dart';

/// Credential actions exposed in provider add/edit/detail UI.
enum ProviderCredentialActionKind {
  login,
  importGlobal,
  importFile,
  importDirectory,
  revoke,
}

/// Declares which actions a CLI supports for a given provider row.
class ProviderCredentialActionSpec {
  const ProviderCredentialActionSpec({
    required this.kind,
    required this.labelKey,
    this.primary = false,
    this.showWhenReady = true,
  });

  final ProviderCredentialActionKind kind;

  /// Localization key for the action label, resolved by the host.
  final String labelKey;

  /// Renders as [FilledButton.tonal] when true.
  final bool primary;

  /// When false, hide this action after credentials are ready (e.g. login).
  /// When true, keep visible when ready (e.g. import, revoke / sign out).
  final bool showWhenReady;
}

/// Optional inputs for file/directory credential imports.
class ProviderCredentialActionInput {
  const ProviderCredentialActionInput({
    this.provider,
    this.pickedPath,
    this.replace = false,
    this.homeDirectory,
  });

  final AppProviderConfig? provider;
  final String? pickedPath;
  final bool replace;
  final String? homeDirectory;
}
