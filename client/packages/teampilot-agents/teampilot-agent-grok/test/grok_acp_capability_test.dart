import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_grok/teampilot_agent_grok.dart';

void main() {
  group('ACP auth surface', () {
    test('authenticate method is grok.com except for API-key seats', () async {
      const acp = GrokAcpCapability();
      expect(acp.authenticateMethodId, GrokConstants.oauthMethodId);
      expect(
        await acp.resolveAuthenticateMethodId({
          GrokConstants.homeEnvKey: '/runtime/grok',
        }),
        GrokConstants.oauthMethodId,
      );
      expect(
        await acp.resolveAuthenticateMethodId({
          GrokConstants.homeEnvKey: '/runtime/grok',
          GrokConstants.apiKeyEnvKey: 'xai-key',
        }),
        isNull,
      );
    });

    test('OAuth seats do not fall back to the app-wide API key', () {
      const acp = GrokAcpCapability(credentialSource: _appWideKey);

      final oauthEnv = acp.buildEnvironment(
        sessionToolDir: '/runtime/grok',
        workingDirectory: '/work',
        baseEnv: const {
          GrokConstants.authProviderCommandEnvKey: "sh '/runtime/grok/bin/x'",
        },
      );
      expect(oauthEnv, isNot(contains(GrokConstants.apiKeyEnvKey)));

      final apiKeyEnv = acp.buildEnvironment(
        sessionToolDir: '/runtime/grok',
        workingDirectory: '/work',
      );
      expect(apiKeyEnv[GrokConstants.apiKeyEnvKey], 'app-wide-key');

      final boundEnv = acp.buildEnvironment(
        sessionToolDir: '/runtime/grok',
        workingDirectory: '/work',
        baseEnv: const {GrokConstants.apiKeyEnvKey: 'seat-key'},
      );
      expect(boundEnv[GrokConstants.apiKeyEnvKey], 'seat-key');
    });
  });
}

String? _appWideKey() => 'app-wide-key';
