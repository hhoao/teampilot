import 'package:teampilot_common/agent_id.dart';

import '../../l10n/app_localizations.dart';
import 'package:teampilot_common/teampilot_common.dart';

String providerCredentialSuccessMessage(AppLocalizations l10n, AgentId cli) {
  return switch (cli.value) {
    'claude' => l10n.claude.officialCredentialsActionSuccess,
    'cursor' => l10n.cursor.credentialsActionSuccess,
    'codex' => l10n.codex.credentialsActionSuccess,
    'opencode' => l10n.opencode.credentialsActionSuccess,
    'flashskyai' => l10n.appProvider.toolFlashskyai,
    'gemini' => l10n.appProvider.toolGemini,
    'codebuddy' => l10n.codebuddy.credentialsSignedIn,
    'antigravity' => l10n.antigravity.credentialsSignedIn,
    'qoder' => l10n.qoder.credentialsSignedIn,
    'qoder-cn' => l10n.qoder.credentialsSignedIn,
    'grok' => l10n.grok.credentialsSignedIn,
    _ => cli.value,
  };
}

String providerCredentialFailureMessage(
  AppLocalizations l10n,
  AgentId cli,
  CredentialActionResult result,
) {
  final failure = result.failure;
  if (failure == null) {
    return _genericFailureMessage(l10n, cli);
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

String _genericFailureMessage(AppLocalizations l10n, AgentId cli) {
  return switch (cli.value) {
    'claude' => l10n.claude.officialCredentialsActionFailed,
    'cursor' => l10n.cursor.credentialsActionFailed,
    'codex' => l10n.codex.credentialsActionFailed,
    'opencode' => l10n.opencode.credentialsActionFailed,
    'flashskyai' => l10n.appProvider.toolFlashskyai,
    'gemini' => l10n.appProvider.toolGemini,
    'codebuddy' => l10n.codebuddy.credentialsActionFailed,
    'antigravity' => l10n.antigravity.credentialsActionFailed,
    'qoder' => l10n.qoder.credentialsActionFailed,
    'qoder-cn' => l10n.qoder.credentialsActionFailed,
    'grok' => l10n.grok.credentialsActionFailed,
    _ => cli.value,
  };
}
