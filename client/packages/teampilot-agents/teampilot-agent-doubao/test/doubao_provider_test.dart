import 'package:flutter_test/flutter_test.dart';
import 'package:teampilot_agent_api/teampilot_agent_api.dart';
import 'package:teampilot_agent_doubao/teampilot_agent_doubao.dart';
import 'package:teampilot_common/teampilot_common.dart';

void main() {
  const provider = DoubaoProviderCapability();
  const config = AppProviderConfig(
    id: 'doubao',
    cli: AgentId('doubao'),
    name: 'Doubao',
  );

  test('official preset hides keys and invented model ids', () {
    expect(provider.defaultOfficialProviderId, 'doubao');
    expect(provider.presets.single.id, 'doubao');
    expect(provider.presets.single.template.websiteUrl, 'https://www.doubao.com');
    expect(provider.hidesApiKeyFields(config), isTrue);
    expect(provider.appliesTo(config), isFalse);
    expect(provider.hasModelPanel, isFalse);
    expect(provider.pickerMode(config), ProviderModelPickerMode.hidden);
    expect(provider.catalogSources, isEmpty);
    final raw = {'keep': true};
    expect(
      identical(provider.normalizeConfig(providerId: 'doubao', config: raw), raw),
      isTrue,
    );
  });

  test('effort is always available at the seven CLI levels', () {
    expect(provider.teamPickerPlacement(), EffortPickerPlacement.team);
    expect(provider.memberPickerPlacement(), EffortPickerPlacement.member);
    expect(
      provider.providerPickerPlacement(config),
      EffortPickerPlacement.hidden,
    );
    expect(provider.isApplicable(model: ''), isTrue);
    expect(provider.effortCandidates(model: ''), doubaoEffortLevels);
    expect(provider.defaultEffort(model: ''), 'medium');
    expect(doubaoEffortLevels, [
      'none',
      'minimal',
      'low',
      'medium',
      'high',
      'xhigh',
      'max',
    ]);
  });
}
