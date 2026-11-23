import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot/services/cli/codex/capabilities/provider.dart';
import 'package:teampilot_agents_bundle/built_in_capabilities.dart';

void main() {
  final capability = CodexProviderCapability();

  group('CodexProviderFormCapability', () {
    test('buildConfig writes model_reasoning_effort when set', () {
      final config = capability.buildConfig(
        const ProviderFormInput(
          baseUrl: '',
          defaultModel: '',
          apiKeyField: 'OPENAI_API_KEY',
          config: {'auth': <String, Object?>{}},
          extra: {CodexFormExtraKeys.effort: 'high'},
        ),
      );

      expect(config['model_reasoning_effort'], 'high');
    });

    test('buildConfig removes model_reasoning_effort when effort empty', () {
      final config = capability.buildConfig(
        ProviderFormInput(
          baseUrl: '',
          defaultModel: '',
          apiKeyField: 'OPENAI_API_KEY',
          config: {
            'auth': <String, Object?>{},
            'model_reasoning_effort': 'medium',
          },
          extra: const {CodexFormExtraKeys.effort: ''},
        ),
      );

      expect(config.containsKey('model_reasoning_effort'), isFalse);
    });
  });
}
