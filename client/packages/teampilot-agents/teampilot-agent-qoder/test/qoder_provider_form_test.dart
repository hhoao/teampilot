import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_qoder/teampilot_agent_qoder.dart';

void main() {
  const capability = QoderProviderCapability();

  test('consumes the per-model context-window override', () {
    expect(capability, isA<ModelContextWindowCapability>());
    expect(capability.supportsContextWindowOverride, isTrue);
    expect(
      capability.reportedContextWindow(
        providerId: 'qoder',
        modelId: 'glm-5.3',
      ),
      isNull,
    );
  });

  test('maps effort into the provider config', () {
    final config = capability.buildConfig(
      const ProviderFormInput(
        baseUrl: '',
        apiKeyField: 'api_key',
        config: {'keep': true},
        extra: {'reasoningEffort': 'xhigh'},
      ),
    );

    expect(config['reasoningEffort'], 'xhigh');
    expect(config['keep'], isTrue);
  });

  test('preserves the legacy provider-wide context window', () {
    final config = capability.buildConfig(
      const ProviderFormInput(
        baseUrl: '',
        apiKeyField: 'api_key',
        config: {'contextWindow': 300000},
        extra: {},
      ),
    );

    expect(config['contextWindow'], 300000);
  });

  test('offers the CLI reasoning effort levels', () {
    final levels = capability.effortCandidates(model: 'qfmodel');

    expect(
      levels,
      containsAll([
        'auto',
        'none',
        'low',
        'medium',
        'high',
        'xhigh',
        'max',
        'ultracode',
      ]),
    );
    expect(capability.isApplicable(model: 'qfmodel'), isTrue);
    expect(capability.defaultEffort(model: 'qfmodel'), '');
  });
}
