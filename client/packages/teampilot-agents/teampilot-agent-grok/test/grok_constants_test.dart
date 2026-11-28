import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

void main() {
  test('grok constants expose the new env key and file names', () {
    expect(
      GrokConstants.authProviderCommandEnvKey,
      'GROK_AUTH_PROVIDER_COMMAND',
    );
    expect(GrokConstants.leaseConfigFileName, 'credential-lease.json');
    expect(GrokConstants.leaseShimFileName, 'teampilot-grok-auth');
  });

  test('grok constants expose the ACP oauth method id', () {
    expect(GrokConstants.oauthMethodId, 'grok.com');
  });
}
