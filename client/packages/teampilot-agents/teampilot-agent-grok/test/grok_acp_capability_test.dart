import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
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

  test('omits additionalDirectories from session requests', () {
    // Grok rejects `session/new` with "additionalDirectories is not supported:
    // a session works only in its cwd".
    const cap = GrokAcpCapability();
    expect(cap.supportsAdditionalDirectories, isFalse);
  });

  test('does not declare an ACP mode table', () {
    // `grok agent stdio` advertises no `modes` in `session/new` (permission
    // mode is a launch flag, not an ACP control), so a package table would
    // render a row `session/set_mode` can never apply.
    const cap = GrokAcpCapability();
    expect(cap, isNot(isA<AcpModeCatalogCapability>()));
    expect(cap, isNot(isA<AcpPreferenceDefaultsCapability>()));
  });
}

String? _appWideKey() => 'app-wide-key';
