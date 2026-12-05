import '../../l10n/agent_localization.dart';
import '../../services/cli/cli_display_name.dart';
import '../../services/cli/agent_capability_catalog.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

String providerCredentialActionLabel(
  AppLocalizations l10n,
  ProviderCredentialActionSpec spec,
) {
  final labelArgs = <Symbol, Object?>{
    for (final entry in spec.labelArgs.entries) Symbol(entry.key): entry.value,
  };
  final overrideKey = spec.labelKeyOverride;
  if (overrideKey != null) {
    return l10n.providerCredentialText(overrideKey, namedArgs: labelArgs);
  }
  final key = switch (spec.kind) {
    ProviderCredentialActionKind.login =>
      spec.labelArgs.containsKey('loginName')
          ? 'provider.credentialsLoginWith'
          : 'provider.credentialsLogin',
    ProviderCredentialActionKind.importGlobal =>
      spec.labelArgs.containsKey('path')
          ? 'provider.credentialsImportFrom'
          : 'provider.credentialsImportExisting',
    ProviderCredentialActionKind.importFile =>
      spec.labelArgs.containsKey('fileName')
          ? 'provider.credentialsImportNamedFile'
          : 'provider.credentialsImportFile',
    ProviderCredentialActionKind.importDirectory =>
      'provider.credentialsImportDirectory',
    ProviderCredentialActionKind.revoke => 'provider.credentialsRevoke',
  };
  return l10n.providerCredentialText(key, namedArgs: labelArgs);
}

String providerCredentialBindingText(
  AppLocalizations l10n,
  AgentId cli,
  ProviderCapability capability,
  String key, {
  required AgentCapabilityCatalog registry,
}) {
  final directory = capability.credentialBindingDirectory;
  final namedArgs = switch (key) {
    'credentialBindingLinked' => {
      if (directory != null) #credentialDirectory: directory,
    },
    'credentialBindingIsolatedHint' => {
      #cliName: cliDisplayName(cli, l10n, registry: registry),
    },
    _ => const <Symbol, Object?>{},
  };
  return l10n.providerCredentialText('provider.$key', namedArgs: namedArgs);
}

String providerCredentialBindingHintText(
  AppLocalizations l10n,
  AgentId cli,
  String key, {
  required AgentCapabilityCatalog registry,
}) {
  return l10n.providerCredentialText(
    'provider.$key',
    cliName: cliDisplayName(cli, l10n, registry: registry),
  );
}

String providerCredentialRevokeConfirmMessage(
  AppLocalizations l10n,
  AppProviderConfig provider, {
  String? messageKey,
}) {
  return l10n.providerCredentialText(
    messageKey ?? 'provider.credentialsRevokeConfirm',
    providerName: provider.name,
  );
}

String providerCredentialSuccessMessage(
  AppLocalizations l10n,
  AgentId cli, {
  required AgentCapabilityCatalog registry,
  ProviderCredentialSuccessStyle style = ProviderCredentialSuccessStyle.updated,
}) {
  final cliName = cliDisplayName(cli, l10n, registry: registry);
  return switch (style) {
    ProviderCredentialSuccessStyle.updated =>
      l10n.provider.credentialsActionSuccess,
    ProviderCredentialSuccessStyle.signedIn =>
      l10n.provider.credentialsSignedIn(cliName: cliName),
    ProviderCredentialSuccessStyle.signedInSimple =>
      l10n.provider.credentialsSignedInSimple,
  };
}

String providerCredentialFailureMessage(
  AppLocalizations l10n,
  AgentId cli,
  CredentialActionResult result, {
  required AgentCapabilityCatalog registry,
  ProviderCredentialFailureStyle style =
      ProviderCredentialFailureStyle.updateFailed,
}) {
  final failure = result.failure;
  if (failure == null) {
    return _genericFailureMessage(l10n, cli, registry: registry, style: style);
  }

  return switch (failure.code) {
    CredentialActionFailureCode.unsupported =>
      l10n.provider.credentialsFailureUnsupported,
    CredentialActionFailureCode.serviceUnavailable =>
      l10n.provider.credentialsFailureServiceUnavailable,
    CredentialActionFailureCode.providerNotFound =>
      l10n.provider.credentialsFailureProviderNotFound,
    CredentialActionFailureCode.pathRequired =>
      l10n.provider.credentialsFailurePathRequired,
    CredentialActionFailureCode.sourceMissing =>
      l10n.provider.credentialsFailureSourceMissing(
        path: failure.path ?? failure.detail ?? '',
      ),
    CredentialActionFailureCode.sourceUnreadable =>
      l10n.provider.credentialsFailureSourceUnreadable(
        path: failure.path ?? failure.detail ?? '',
      ),
    CredentialActionFailureCode.providerEntryMissing =>
      _providerEntryMissingMessage(l10n, failure),
    CredentialActionFailureCode.invalidCredential =>
      l10n.provider.credentialsFailureInvalidCredential,
    CredentialActionFailureCode.destinationExists =>
      l10n.provider.credentialsFailureDestinationExists,
    CredentialActionFailureCode.requiredFileMissing =>
      l10n.provider.credentialsFailureRequiredFileMissing(
        path: failure.path ?? failure.detail ?? '',
      ),
    CredentialActionFailureCode.loginFailed =>
      l10n.provider.credentialsFailureLoginFailed(
        exitCode: failure.exitCode ?? -1,
      ),
    CredentialActionFailureCode.loginProcessError =>
      l10n.provider.credentialsFailureLoginProcessError(
        detail: failure.detail ?? '',
      ),
    CredentialActionFailureCode.revokeFailed =>
      l10n.provider.credentialsFailureRevokeFailed,
    CredentialActionFailureCode.verifyFailed =>
      l10n.provider.credentialsFailureVerifyFailed,
    CredentialActionFailureCode.statusRefreshFailed =>
      l10n.provider.credentialsFailureStatusRefreshFailed,
  };
}

String _providerEntryMissingMessage(
  AppLocalizations l10n,
  CredentialActionFailure failure,
) {
  final path = failure.path ?? '';
  final providerId = failure.providerId ?? '';
  final keys = failure.availableProviderIds;
  if (keys.isNotEmpty) {
    return l10n.provider.credentialsFailureProviderEntryMissingWithKeys(
      providerId: providerId,
      path: path,
      keys: keys.join(', '),
    );
  }
  return l10n.provider.credentialsFailureProviderEntryMissing(
    providerId: providerId,
    path: path,
  );
}

String _genericFailureMessage(
  AppLocalizations l10n,
  AgentId cli, {
  required AgentCapabilityCatalog registry,
  required ProviderCredentialFailureStyle style,
}) {
  final agentName = cliDisplayName(cli, l10n, registry: registry);
  return switch (style) {
    ProviderCredentialFailureStyle.updateFailed =>
      l10n.provider.credentialsActionFailed,
    ProviderCredentialFailureStyle.actionFailedWithName =>
      l10n.provider.credentialsActionFailedWithName(agentName: agentName),
    ProviderCredentialFailureStyle.signInFailed =>
      l10n.provider.credentialsSignInFailed(agentName: agentName),
  };
}
