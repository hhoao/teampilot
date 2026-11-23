import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

void main() {
  group('CodexAuthArtifacts', () {
    test('accepts non-proxy API key', () {
      expect(
        CodexAuthArtifacts.authJsonIndicatesReady(
          '{"OPENAI_API_KEY":"sk-test"}',
        ),
        isTrue,
      );
    });

    test('rejects proxy managed token only', () {
      expect(
        CodexAuthArtifacts.authJsonIndicatesReady(
          '{"OPENAI_API_KEY":"PROXY_MANAGED"}',
        ),
        isFalse,
      );
    });

    test('accepts oauth style payload', () {
      expect(
        CodexAuthArtifacts.authJsonIndicatesReady(
          '{"tokens":{"access_token":"abc"}}',
        ),
        isTrue,
      );
    });
  });
}
