import 'package:teampilot_agent_api/teampilot_agent_api.dart';

/// Credential actions exposed in provider add/edit/detail UI.
enum ProviderCredentialActionKind {
  login,
  importGlobal,
  importFile,
  importDirectory,
  revoke,
}

enum ProviderCredentialSuccessStyle { updated, signedIn, signedInSimple }

enum ProviderCredentialFailureStyle {
  updateFailed,
  actionFailedWithName,
  signInFailed,
}

/// Declares which actions a CLI supports for a given provider row.
class ProviderCredentialActionSpec {
  const ProviderCredentialActionSpec({
    required this.kind,
    this.labelKeyOverride,
    this.labelArgs = const {},
    this.primary = false,
    this.showWhenReady = true,
  });

  final ProviderCredentialActionKind kind;

  /// Optional full localization key for agent-specific action copy.
  final String? labelKeyOverride;

  /// Named placeholder values owned by the action declaration.
  final Map<String, Object?> labelArgs;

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
