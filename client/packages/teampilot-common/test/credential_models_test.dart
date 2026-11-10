import 'package:teampilot_common/teampilot_common.dart';
import 'package:test/test.dart';

void main() {
  test('CredentialLinkResult exposes the four link outcomes', () {
    expect(CredentialLinkResult.values, [
      CredentialLinkResult.alreadyPresent,
      CredentialLinkResult.linked,
      CredentialLinkResult.copied,
      CredentialLinkResult.missing,
    ]);
  });

  test('CredentialProbe.isReady reflects status', () {
    const ready = CredentialProbe(
      providerId: 'p',
      status: CredentialStatus.ready,
      credentialPath: '/home/.claude',
    );
    const missing = CredentialProbe(
      providerId: 'p',
      status: CredentialStatus.missing,
      credentialPath: '/home/.claude',
    );
    expect(ready.isReady, isTrue);
    expect(missing.isReady, isFalse);
    expect(ready.updatedAt, isNull);
    expect(ready.providerId, 'p');
  });

  test('CredentialActionResult success and failure factories', () {
    expect(CredentialActionResult.success.ok, isTrue);
    expect(CredentialActionResult.success.failure, isNull);

    final unsupported = CredentialActionResult.unsupported();
    expect(unsupported.ok, isFalse);
    expect(unsupported.failure!.code,
        CredentialActionFailureCode.unsupported);

    final unavailable = CredentialActionResult.serviceUnavailable();
    expect(unavailable.failure!.code,
        CredentialActionFailureCode.serviceUnavailable);

    final custom = CredentialActionResult.failure(
      const CredentialActionFailure(
        code: CredentialActionFailureCode.invalidCredential,
        detail: 'bad',
        exitCode: 2,
      ),
    );
    expect(custom.failure!.detail, 'bad');
    expect(custom.failure!.exitCode, 2);
  });
}
