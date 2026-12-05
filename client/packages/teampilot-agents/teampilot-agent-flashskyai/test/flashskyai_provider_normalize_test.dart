import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_flashskyai/teampilot_agent_flashskyai.dart';

void main() {
  test('flashskyai stamps the provider id into every model entry', () {
    const cap = FlashskyaiProviderCapability();
    final normalized = cap.normalizeConfig(
      providerId: 'p1',
      config: {
        'models': {
          'm1': {'name': 'm1', 'provider': 'old'},
          'm2': 'raw',
        },
      },
    );
    expect(normalized['models'], {
      'm1': {'name': 'm1', 'provider': 'p1'},
      'm2': 'raw',
    });
  });

  test('FlashskyaiProviderCapability keeps the same behavior', () {
    const cap = FlashskyaiProviderCapability();
    expect(
      cap.normalizeConfig(
        providerId: 'x',
        config: {
          'models': {
            'm': {'provider': 'old'},
          },
        },
      ),
      {
        'models': {
          'm': {'provider': 'x'},
        },
      },
    );
    expect(cap.normalizeConfig(providerId: 'x', config: const {}), isEmpty);
  });
}
