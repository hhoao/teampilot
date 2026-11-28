import '../../l10n/l10n_extensions.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_common/teampilot_common.dart';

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
  String? messageKey,
}) {
  return messageKey == null
      ? cli.value
      : l10n.providerCredentialText(messageKey);
}

String providerCredentialFailureMessage(
  AppLocalizations l10n,
  AgentId cli,
  CredentialActionResult result, {
  String? messageKey,
}) {
  final failure = result.failure;
  if (failure == null) {
    return _genericFailureMessage(l10n, cli, messageKey: messageKey);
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
  String? messageKey,
}) {
  return messageKey == null
      ? cli.value
      : l10n.providerCredentialText(messageKey);
}
